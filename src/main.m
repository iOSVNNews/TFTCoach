// TFT Coach — chạy model TFT-Qwen3-0.6B ngay trên iPhone bằng llama.cpp (Metal).
#import <UIKit/UIKit.h>
#import <UserNotifications/UserNotifications.h>
#import <stdatomic.h>
#import "tft_comp_advisor.h"
#import "tft_engine.h"
#import "tft_comp_views.h"
#import "tft_hook_bridge.h"
#import "tft_meta_store.h"
#import "tft_hud_overlay.h"
#import "tft_pip_overlay.h"
#import "tft_predictor.h"

static NSString *const kModelFileName = @"tft-qwen3-0.6b-q8_0.gguf";
static NSString *const kModelURL = @"https://media.githubusercontent.com/media/34306/LLM_TFT/main/gguf/tft-qwen3-0.6b-q8_0.gguf";
static const long long kModelBytes = 639447008LL;

static NSString *const kSystemDecision = @"Bạn là huấn luyện viên TFT Set 19 cấp Thách Đấu, điều khiển tool tự chơi. Đọc trạng thái và chỉ trả lời đúng một object JSON theo yêu cầu.";
static NSString *const kSystemKnowledge = @"Bạn là chuyên gia TFT Set 19. Trả lời ngắn gọn, chính xác bằng tiếng Việt.";

// Chuỗi C (UTF-8) → NSString. Không dùng %s trong stringWithFormat: iOS đọc %s theo bảng mã MacRoman
// nên tiếng Việt bị vỡ thành ký tự lạ (lỗi font).
static NSString *U(const char *s) {
    if (!s) return @"";
    return [NSString stringWithUTF8String:s] ?: @"";
}

#pragma mark - Modes

typedef NS_ENUM(NSInteger, TFTMode) {
    TFTModePlan = 0,
    TFTModeEconomy,
    TFTModeAugment,
    TFTModeItem,
    TFTModeKnowledge,
    TFTModeCount
};

static NSString *ModeTitle(TFTMode m) {
    switch (m) {
        case TFTModePlan: return @"Kế hoạch vòng";
        case TFTModeEconomy: return @"Kinh tế: save / level / roll";
        case TFTModeAugment: return @"Chọn lõi (augment)";
        case TFTModeItem: return @"Ai cầm đồ";
        case TFTModeKnowledge: return @"Hỏi đáp kiến thức";
        default: return @"";
    }
}

static NSString *ModeIcon(TFTMode m) {
    switch (m) {
        case TFTModePlan: return @"list.bullet.rectangle";
        case TFTModeEconomy: return @"dollarsign.circle";
        case TFTModeAugment: return @"sparkles";
        case TFTModeItem: return @"shield.lefthalf.filled";
        case TFTModeKnowledge: return @"questionmark.bubble";
        default: return @"circle";
    }
}

static int ModeMaxTokens(TFTMode m) {
    return m == TFTModeKnowledge ? 450 : (m == TFTModePlan ? 360 : 260);
}

static NSString *ModeTemplate(TFTMode m) {
    switch (m) {
        case TFTModePlan:
            return @"Kế hoạch vòng chuẩn bị: tiết kiệm/lên cấp/roll, mua tướng nào trong shop, bán tướng nào ở hàng chờ, tướng nào vào sân (in), tướng nào ra hàng chờ (out), ai là carry, ghép đồ gì cho ai (items), ai đứng hàng trước (front). Nghĩ ngắn rồi trả JSON {\"action\": \"save|level|roll\", \"buy\": [], \"sell\": [], \"in\": [], \"out\": [], \"carry\": \"\", \"items\": {}, \"front\": []}.\n"
                    "Vòng 4-3. Level 7 (XP 38/60), vàng 44, máu 57, ra sân tối đa 7. Chuỗi: thắng 3. Mốc top 4: level 7.3, máu 56.\n"
                    "Đội meta: Renegade Qiyana (Ekko, Evelynn, Gragas, Graves, K'Sante, Kennen, Qiyana).\n"
                    "Trên sàn: Ekko 2★ [Evenshroud, Spirit Visage], Neeko 1★, Evelynn 3★, Gragas 3★, Ezreal 3★ [Red Buff], Viego 1★.\n"
                    "Hàng chờ: K'Sante 2★, Qiyana 2★ [Edge of Night, Hand Of Justice], Swain 1★, Kennen 1★, Yone 1★.\n"
                    "Đồ chờ: Tear Of The Goddess, Recurve Bow, Giant's Belt, B.F. Sword.\n"
                    "Shop: Braum 3v, Bard 3v, Renekton 2v, Seraphine 2v, Neeko 1v.\n"
                    "Tộc/hệ: K/DA 3, Encore 2, Juggernaut 2, Prodigy 2, Choreographer 1, Heartsteel 1, Pentakill 1, Renegade 1.";
        case TFTModeEconomy:
            return @"Vòng 4-6. Level 8 (XP 6/68), vàng 2, máu 28. Chuỗi: thua 1. Mốc người về top 4 ở vòng này: level 7.7, máu 46.\n"
                    "Đội: chưa rõ, carry chính chưa rõ.\n"
                    "Tộc/hệ: Manager 2, Arcanist 1, Bodyguard 1, Classical 1, Heartsteel 1.\n"
                    "Shop: Syndra, Ziggs, Leona, Yuumi, Draven.\n"
                    "Chọn cho vòng chuẩn bị này: save (giữ vàng lấy lãi), level (mua XP), roll (đổi shop tìm tướng). Nghĩ ngắn rồi trả JSON: {\"action\": \"save|level|roll\"}";
        case TFTModeAugment:
            return @"Vòng 3-2. Đội hình đang theo: Pentakill Kayle Olaf (Gnar, Karthus, Kayle, Locke, Mordekaiser, Olaf).\n"
                    "Lõi được chọn:\n"
                    "1) Rolling For Days [MetaTFT: chung S]: Gain 10 free Shop rerolls.\n"
                    "2) Recombobulator [MetaTFT: chung B]: Champions on your board permanently transform into random champions 1 cost tier higher (max 5). Gain 2 Magnetic Removers and 3 free rerolls.\n"
                    "3) Cognitive Tax [MetaTFT: chung B]: Gain 8 gold and 1 XP.\n"
                    "Chọn 1 lõi. Nghĩ ngắn rồi trả JSON: {\"pick\": 1|2|3}";
        case TFTModeItem:
            return @"Đồ cần lắp: Titan's Resolve.\n"
                    "Tướng trên sân: Renekton (2v, món này top 6 của tướng), Taric (1v), Jax (2v, món này top 1 của tướng), K'Sante (3v), Galio (3v), Bard (3v).\n"
                    "Ai nên cầm? Nghĩ ngắn rồi trả JSON: {\"holder\": \"tên tướng\"}";
        case TFTModeKnowledge:
            return @"Build đồ cho Ahri thế nào?";
        default:
            return @"";
    }
}

#pragma mark - Output formatting

static NSString *JoinList(id v) {
    if ([v isKindOfClass:[NSArray class]]) {
        NSArray *a = v;
        if (a.count == 0) return @"(không)";
        NSMutableArray *parts = [NSMutableArray array];
        for (id x in a) [parts addObject:[x description]];
        return [parts componentsJoinedByString:@", "];
    }
    if (v == nil || v == [NSNull null]) return @"(không)";
    NSString *s = [v description];
    return s.length ? s : @"(không)";
}

static NSString *ActionText(NSString *a) {
    NSString *k = a.lowercaseString;
    if ([k isEqualToString:@"save"]) return @"TIẾT KIỆM — giữ vàng lấy lãi";
    if ([k isEqualToString:@"level"]) return @"LÊN CẤP — mua XP";
    if ([k isEqualToString:@"roll"]) return @"ROLL — đổi shop tìm tướng";
    return a;
}

// Turns the model's JSON into easy-to-read Vietnamese lines.
static NSString *SummaryFromJSON(NSDictionary *d) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSArray *order = @[@"action", @"pick", @"holder", @"carry", @"buy", @"sell", @"in", @"out", @"front", @"items"];
    NSDictionary *labels = @{
        @"action": @"Hành động", @"pick": @"Chọn lõi số", @"holder": @"Đưa đồ cho",
        @"carry": @"Carry chính", @"buy": @"Mua", @"sell": @"Bán", @"in": @"Đưa vào sân",
        @"out": @"Rút về hàng chờ", @"front": @"Hàng trước", @"items": @"Ghép đồ"
    };
    NSMutableArray *keys = [NSMutableArray array];
    for (NSString *k in order) if (d[k]) [keys addObject:k];
    for (NSString *k in d) if (![keys containsObject:k]) [keys addObject:k];

    for (NSString *k in keys) {
        id v = d[k];
        NSString *label = labels[k] ?: k;
        if ([k isEqualToString:@"action"] && [v isKindOfClass:[NSString class]]) {
            [lines addObject:[NSString stringWithFormat:@"%@: %@", label, ActionText(v)]];
        } else if ([v isKindOfClass:[NSDictionary class]]) {
            NSDictionary *m = v;
            if (m.count == 0) {
                [lines addObject:[NSString stringWithFormat:@"%@: (không)", label]];
            } else {
                [lines addObject:[NSString stringWithFormat:@"%@:", label]];
                for (NSString *unit in m) {
                    [lines addObject:[NSString stringWithFormat:@"   • %@: %@", unit, JoinList(m[unit])]];
                }
            }
        } else {
            [lines addObject:[NSString stringWithFormat:@"%@: %@", label, JoinList(v)]];
        }
    }
    return [lines componentsJoinedByString:@"\n"];
}

#pragma mark - View controller

@interface CoachViewController : UIViewController <UITextViewDelegate, NSURLSessionDownloadDelegate>
@end

@implementation CoachViewController {
    TFTMode _mode;
    CGFloat _fontSize;
    tft_engine *_engine;
    dispatch_queue_t _queue;
    atomic_bool _stop;
    BOOL _busy;
    BOOL _usingGPU;
    NSMutableString *_raw;

    UIScrollView *_scroll;
    UIStackView *_stack;
    UILabel *_statusLabel;
    UIProgressView *_progress;
    UIButton *_downloadButton;
    UIButton *_modeButton;
    UITextView *_input;
    UIButton *_askButton;
    UILabel *_resultTitle;
    UITextView *_answer;
    UILabel *_thinkTitle;
    UITextView *_think;
    UILabel *_speedLabel;
    NSMutableArray<UIView *> *_scalable;
    NSURLSession *_session;

    tft_predictor_state _predictor;
    tft_parsed_state _parsed;
    tft_econ_advice _lastAdvice;
    int _compIndex;
    BOOL _alertsEnabled;
    TFTCoachHUDView *_hudPreview;
    UITextView *_econBanner;
    TFTPiPOverlayController *_pip;
    UIButton *_pipButton;
    UIButton *_alertButton;
    UIButton *_compButton;
    UIButton *_metaRefreshButton;
    UILabel *_metaInfoLabel;
    TFTCompCardView *_compCard;
    TFTMetaComp *_selectedComp;
    NSString *_selectedCompId;
    NSMutableArray<UIButton *> *_gridButtons;
    NSTimer *_metaTimer;
    NSString *_lastThink;
    NSString *_lastDecision;
    NSString *_lastAlertKey;
    double _lastElapsedSecs;
    uint64_t _lastHookSeq;
    NSTimer *_hookTimer;
}

- (instancetype)init {
    if ((self = [super init])) {
        _queue = dispatch_queue_create("tft.engine", DISPATCH_QUEUE_SERIAL);
        _raw = [NSMutableString string];
        _scalable = [NSMutableArray array];
        NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
        _fontSize = [ud doubleForKey:@"fontSize"] ?: 21.0;
        _mode = (TFTMode)[ud integerForKey:@"mode"];
        if (_mode < 0 || _mode >= TFTModeCount) _mode = TFTModePlan;
        _gridButtons = [NSMutableArray array];
        _selectedCompId = [ud stringForKey:@"selectedMetaCompId"];
        NSDictionary *saved = [ud dictionaryForKey:@"selectedMetaComp"];
        if (saved) _selectedComp = [TFTMetaComp compFromDictionary:saved];
        if ([_selectedCompId hasPrefix:@"preset:"]) {
            _selectedComp = nil;
            _compIndex = tft_comp_find_by_id([_selectedCompId substringFromIndex:7].UTF8String);
        } else if (!_selectedComp) {
            _compIndex = tft_comp_find_by_id([ud stringForKey:@"selectedCompId"].UTF8String);
        }
        _alertsEnabled = ([ud objectForKey:@"alertsEnabled"] != nil) ? [ud boolForKey:@"alertsEnabled"] : YES;
        atomic_store(&_stop, false);

        tft_predictor_init(&_predictor);
        NSString *statePath = [self predictorStatePath];
        if (statePath) tft_predictor_load(&_predictor, statePath.UTF8String);
    }
    return self;
}

- (void)dealloc {
    [_hookTimer invalidate];
    [_metaTimer invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (const tft_comp_preset *)currentPreset {
    return _selectedComp ? [_selectedComp preset] : tft_comp_get(_compIndex);
}

#pragma mark Layout

- (UIButton *)smallButton:(NSString *)title icon:(NSString *)icon action:(SEL)sel {
    UIButtonConfiguration *c = [UIButtonConfiguration tintedButtonConfiguration];
    c.title = title;
    if (icon) c.image = [UIImage systemImageNamed:icon];
    c.imagePadding = 6;
    c.cornerStyle = UIButtonConfigurationCornerStyleMedium;
    UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:nil];
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    [_scalable addObject:b];
    return b;
}

// Nút trong lưới: biểu tượng trên, chữ dưới 1 dòng — không bị dồn chữ dọc.
- (UIButton *)gridButton:(NSString *)title icon:(NSString *)icon action:(SEL)sel {
    UIButtonConfiguration *c = [UIButtonConfiguration tintedButtonConfiguration];
    c.title = title;
    if (icon) c.image = [UIImage systemImageNamed:icon];
    c.imagePlacement = NSDirectionalRectEdgeTop;
    c.imagePadding = 4;
    c.titleLineBreakMode = NSLineBreakByTruncatingTail;
    c.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    c.contentInsets = NSDirectionalEdgeInsetsMake(10, 4, 10, 4);
    UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:nil];
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    b.titleLabel.minimumScaleFactor = 0.6;
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    [_scalable addObject:b];
    [_gridButtons addObject:b];
    return b;
}

- (UIStackView *)rowOf:(NSArray<UIView *> *)views {
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:views];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.distribution = UIStackViewDistributionFillEqually;
    row.spacing = 8;
    return row;
}

- (UILabel *)sectionLabel:(NSString *)text {
    UILabel *l = [UILabel new];
    l.text = text;
    l.numberOfLines = 0;
    [_scalable addObject:l];
    return l;
}

- (UITextView *)textBox:(BOOL)editable {
    UITextView *t = [UITextView new];
    t.editable = editable;
    t.selectable = YES;
    t.scrollEnabled = editable;
    t.backgroundColor = UIColor.secondarySystemBackgroundColor;
    t.layer.cornerRadius = 12;
    t.textContainerInset = UIEdgeInsetsMake(12, 10, 12, 10);
    t.autocorrectionType = UITextAutocorrectionTypeNo;
    t.autocapitalizationType = UITextAutocapitalizationTypeNone;
    t.smartQuotesType = UITextSmartQuotesTypeNo;
    t.smartDashesType = UITextSmartDashesTypeNo;
    [_scalable addObject:t];
    return t;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"TFT Coach";
    self.view.backgroundColor = UIColor.systemBackgroundColor;

    UIBarButtonItem *smaller = [[UIBarButtonItem alloc] initWithTitle:@"A−" style:UIBarButtonItemStylePlain target:self action:@selector(fontSmaller)];
    UIBarButtonItem *bigger = [[UIBarButtonItem alloc] initWithTitle:@"A+" style:UIBarButtonItemStylePlain target:self action:@selector(fontBigger)];
    UIFont *barFont = [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
    for (UIBarButtonItem *it in @[smaller, bigger]) {
        [it setTitleTextAttributes:@{NSFontAttributeName: barFont} forState:UIControlStateNormal];
        [it setTitleTextAttributes:@{NSFontAttributeName: barFont} forState:UIControlStateHighlighted];
    }
    self.navigationItem.rightBarButtonItems = @[bigger, smaller];
    UIBarButtonItem *info = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"info.circle"] style:UIBarButtonItemStylePlain target:self action:@selector(showInfo)];
    self.navigationItem.leftBarButtonItem = info;

    _scroll = [UIScrollView new];
    _scroll.translatesAutoresizingMaskIntoConstraints = NO;
    _scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    _scroll.alwaysBounceVertical = YES;
    [self.view addSubview:_scroll];

    _stack = [UIStackView new];
    _stack.axis = UILayoutConstraintAxisVertical;
    _stack.spacing = 12;
    _stack.translatesAutoresizingMaskIntoConstraints = NO;
    [_scroll addSubview:_stack];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [_scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [_scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [_scroll.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor],
        [_stack.topAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.topAnchor constant:12],
        [_stack.bottomAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.bottomAnchor constant:-24],
        [_stack.leadingAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.leadingAnchor constant:16],
        [_stack.trailingAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.trailingAnchor constant:-16],
    ]];

    // Status + download
    _statusLabel = [self sectionLabel:@"Đang nạp model…"];
    _statusLabel.textColor = UIColor.secondaryLabelColor;
    [_stack addArrangedSubview:_statusLabel];

    _progress = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    _progress.hidden = YES;
    [_stack addArrangedSubview:_progress];

    _downloadButton = [self smallButton:@"Tải model (610 MB)" icon:@"arrow.down.circle" action:@selector(downloadModel)];
    _downloadButton.hidden = YES;
    [_stack addArrangedSubview:_downloadButton];

    // Live HUD card (rank/LP, Model #N, econ save/roll alert, Qwen summary, round win %, lobby pace)
    _hudPreview = [TFTCoachHUDView new];
    [_stack addArrangedSubview:_hudPreview];

    _econBanner = [self textBox:NO];
    _econBanner.textColor = UIColor.labelColor;
    [_stack addArrangedSubview:_econBanner];

    _pip = [[TFTPiPOverlayController alloc] initWithHostView:self.view hudView:_hudPreview];
    __weak typeof(self) weakPiP = self;
    _pip.onError = ^(NSString *msg) { [weakPiP flashStatus:msg]; };
    _pip.onStateChange = ^(BOOL active) { [weakPiP updatePiPButton:active]; };

    _pipButton = [self gridButton:@"HUD nổi" icon:@"pip.enter" action:@selector(togglePiP)];
    _alertButton = [self gridButton:(_alertsEnabled ? @"Báo: Bật" : @"Báo: Tắt")
                               icon:(_alertsEnabled ? @"bell.badge.fill" : @"bell.slash")
                             action:@selector(toggleAlerts)];
    [_stack addArrangedSubview:[self rowOf:@[_pipButton, _alertButton]]];
    [_stack addArrangedSubview:[self rowOf:@[
        [self gridButton:@"Thắng" icon:@"checkmark.circle" action:@selector(recordRoundWon)],
        [self gridButton:@"Thua" icon:@"xmark.circle" action:@selector(recordRoundLost)],
        [self gridButton:@"Ghi trận" icon:@"flag.checkered" action:@selector(recordMatchTapped)],
    ]]];

    // Đội hình đang theo (ảnh tướng + trang bị, tự cập nhật từ lolchess.gg & MetaTFT)
    [_stack setCustomSpacing:18 afterView:_stack.arrangedSubviews.lastObject];
    UILabel *compTitle = [self sectionLabel:@"Đội hình đang theo"];
    [_stack addArrangedSubview:compTitle];
    _compCard = [TFTCompCardView new];
    UITapGestureRecognizer *tapCard = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openCompPicker)];
    [_compCard addGestureRecognizer:tapCard];
    [_stack addArrangedSubview:_compCard];

    _compButton = [self gridButton:@"Đổi đội hình" icon:@"square.grid.3x3.fill" action:@selector(openCompPicker)];
    _metaRefreshButton = [self gridButton:@"Cập nhật meta" icon:@"arrow.clockwise" action:@selector(refreshMetaTapped)];
    [_stack addArrangedSubview:[self rowOf:@[_compButton, _metaRefreshButton]]];
    _metaInfoLabel = [self sectionLabel:@""];
    _metaInfoLabel.textColor = UIColor.secondaryLabelColor;
    [_stack addArrangedSubview:_metaInfoLabel];
    [_stack setCustomSpacing:18 afterView:_metaInfoLabel];

    // Mode menu
    UIButtonConfiguration *mc = [UIButtonConfiguration grayButtonConfiguration];
    mc.imagePadding = 8;
    mc.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    _modeButton = [UIButton buttonWithConfiguration:mc primaryAction:nil];
    _modeButton.showsMenuAsPrimaryAction = YES;
    _modeButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    [_scalable addObject:_modeButton];
    [_stack addArrangedSubview:_modeButton];

    [_stack addArrangedSubview:[self sectionLabel:@"Trạng thái ván (sửa theo ván của bạn):"]];

    _input = [self textBox:YES];
    _input.delegate = self;
    [_input.heightAnchor constraintEqualToConstant:280].active = YES;
    UIToolbar *bar = [[UIToolbar alloc] initWithFrame:CGRectMake(0, 0, 320, 44)];
    UIBarButtonItem *done = [[UIBarButtonItem alloc] initWithTitle:@"Xong" style:UIBarButtonItemStyleDone target:self action:@selector(hideKeyboard)];
    [done setTitleTextAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:20 weight:UIFontWeightSemibold]} forState:UIControlStateNormal];
    bar.items = @[[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil], done];
    [bar sizeToFit];
    _input.inputAccessoryView = bar;
    [_stack addArrangedSubview:_input];

    UIStackView *tools = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self smallButton:@"Mẫu" icon:@"doc.text" action:@selector(resetTemplate)],
        [self smallButton:@"Dán" icon:@"doc.on.clipboard" action:@selector(pasteInput)],
        [self smallButton:@"Xoá" icon:@"trash" action:@selector(clearInput)],
    ]];
    tools.axis = UILayoutConstraintAxisHorizontal;
    tools.distribution = UIStackViewDistributionFillEqually;
    tools.spacing = 8;
    [_stack addArrangedSubview:tools];

    UIButtonConfiguration *ac = [UIButtonConfiguration filledButtonConfiguration];
    ac.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    ac.imagePadding = 10;
    ac.contentInsets = NSDirectionalEdgeInsetsMake(16, 16, 16, 16);
    _askButton = [UIButton buttonWithConfiguration:ac primaryAction:nil];
    [_askButton addTarget:self action:@selector(askTapped) forControlEvents:UIControlEventTouchUpInside];
    [_scalable addObject:_askButton];
    [_stack addArrangedSubview:_askButton];

    _resultTitle = [self sectionLabel:@"Kết quả"];
    [_stack addArrangedSubview:_resultTitle];
    _answer = [self textBox:NO];
    _answer.text = @"Bấm “HỎI MODEL” để nhận gợi ý.";
    [_stack addArrangedSubview:_answer];

    UIStackView *copyRow = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self smallButton:@"Chép kết quả" icon:@"doc.on.doc" action:@selector(copyAnswer)],
        [self smallButton:@"Chép bản gốc" icon:@"curlybraces" action:@selector(copyRaw)],
    ]];
    copyRow.axis = UILayoutConstraintAxisHorizontal;
    copyRow.distribution = UIStackViewDistributionFillEqually;
    copyRow.spacing = 8;
    [_stack addArrangedSubview:copyRow];

    _thinkTitle = [self sectionLabel:@"Model suy nghĩ:"];
    _thinkTitle.textColor = UIColor.secondaryLabelColor;
    [_stack addArrangedSubview:_thinkTitle];
    _think = [self textBox:NO];
    _think.textColor = UIColor.secondaryLabelColor;
    [_stack addArrangedSubview:_think];

    _speedLabel = [self sectionLabel:@""];
    _speedLabel.textColor = UIColor.tertiaryLabelColor;
    [_stack addArrangedSubview:_speedLabel];

    [self showSelectedComp];
    [self rebuildModeMenu];
    [self loadInputForMode];
    [self applyFonts];
    [self updateAskButton];
    [self refreshHUDFromState];

    if (_alertsEnabled) [self requestNotificationPermission];

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(appBackground) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(metaUpdated) name:TFTMetaStoreDidUpdateNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(appForeground) name:UIApplicationWillEnterForegroundNotification object:nil];
    [TFTMetaStore.shared refreshIfStale];
    _metaTimer = [NSTimer scheduledTimerWithTimeInterval:30 * 60 repeats:YES block:^(NSTimer *t) {
        (void)t;
        [TFTMetaStore.shared refreshIfStale];
    }];

    __weak typeof(self) weakSelf = self;
    _hookTimer = [NSTimer scheduledTimerWithTimeInterval:0.75 repeats:YES block:^(NSTimer *t) {
        (void)t;
        [weakSelf pollHookTick];
    }];

    [self startLoadingModel];
}

#pragma mark Meta comps

- (void)appForeground { [TFTMetaStore.shared refreshIfStale]; }

- (void)showSelectedComp {
    if (_selectedComp) {
        [_compCard showComp:_selectedComp];
    } else {
        const tft_comp_preset *p = tft_comp_get(_compIndex);
        if (_compIndex == 0) {
            [_compCard showPlaceholder:@"Tự theo bài trong khung nhập — chạm để chọn đội meta"];
        } else {
            [_compCard showPlaceholder:[NSString stringWithFormat:@"%@ (%@) — chạm để chọn đội meta có ảnh", U(p->name), U(p->style_label)]];
        }
    }
    [self updateMetaInfo];
}

- (void)updateMetaInfo {
    TFTMetaStore *st = TFTMetaStore.shared;
    NSString *info;
    if (st.isRefreshing) {
        info = @"Đang tải meta mới nhất từ lolchess.gg và MetaTFT…";
    } else {
        info = [NSString stringWithFormat:@"Meta %@ · %lu đội%@%@", [st updatedAgoText], (unsigned long)st.comps.count,
                st.patchLabel.length ? @" · " : @"", st.patchLabel];
        if (st.lastError.length) info = [info stringByAppendingFormat:@"\n⚠️ %@", st.lastError];
    }
    _metaInfoLabel.text = info;
    UIButtonConfiguration *c = _metaRefreshButton.configuration;
    c.showsActivityIndicator = st.isRefreshing;
    _metaRefreshButton.configuration = c;
    [self applyFontToButton:_metaRefreshButton bold:NO];
}

- (void)metaUpdated {
    // Đội đang theo cũng được cập nhật đồ/tướng theo meta mới.
    if (_selectedComp) {
        TFTMetaComp *fresh = [TFTMetaStore.shared compWithId:_selectedComp.compId];
        if (fresh && fresh != _selectedComp) {
            _selectedComp = fresh;
            [NSUserDefaults.standardUserDefaults setObject:[fresh dictionary] forKey:@"selectedMetaComp"];
            [_compCard showComp:fresh];
            [self refreshHUDFromState];
        }
    }
    [self updateMetaInfo];
}

- (void)refreshMetaTapped {
    [TFTMetaStore.shared refreshWithCompletion:^(BOOL ok, NSString *message) {
        (void)ok;
        [self flashStatus:message];
    }];
    [self updateMetaInfo];
}

- (void)openCompPicker {
    NSString *sel = _selectedComp ? _selectedComp.compId
                                  : [@"preset:" stringByAppendingString:U(tft_comp_get(_compIndex)->id)];
    __weak typeof(self) weakSelf = self;
    TFTCompListViewController *vc = [[TFTCompListViewController alloc] initWithFontSize:_fontSize selectedId:sel onPick:^(TFTMetaComp *comp, int presetIndex) {
        [weakSelf pickComp:comp preset:presetIndex];
    }];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)pickComp:(TFTMetaComp *)comp preset:(int)presetIndex {
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    if (comp) {
        _selectedComp = comp;
        _selectedCompId = comp.compId;
        [ud setObject:[comp dictionary] forKey:@"selectedMetaComp"];
    } else {
        _selectedComp = nil;
        _compIndex = presetIndex;
        _selectedCompId = [@"preset:" stringByAppendingString:U(tft_comp_get(presetIndex)->id)];
        [ud removeObjectForKey:@"selectedMetaComp"];
    }
    [ud setObject:_selectedCompId forKey:@"selectedMetaCompId"];
    [self showSelectedComp];
    [self refreshHUDFromState];
}

- (void)rebuildModeMenu {
    NSMutableArray *actions = [NSMutableArray array];
    __weak typeof(self) weakSelf = self;
    for (NSInteger i = 0; i < TFTModeCount; i++) {
        UIAction *a = [UIAction actionWithTitle:ModeTitle((TFTMode)i) image:[UIImage systemImageNamed:ModeIcon((TFTMode)i)] identifier:nil handler:^(__kindof UIAction *action) {
            [weakSelf switchToMode:(TFTMode)i];
        }];
        a.state = (i == _mode) ? UIMenuElementStateOn : UIMenuElementStateOff;
        [actions addObject:a];
    }
    _modeButton.menu = [UIMenu menuWithTitle:@"Chọn chế độ" children:actions];
    UIButtonConfiguration *c = _modeButton.configuration;
    c.title = [NSString stringWithFormat:@"Chế độ: %@  ▾", ModeTitle(_mode)];
    c.image = [UIImage systemImageNamed:ModeIcon(_mode)];
    _modeButton.configuration = c;
    [self applyFontToButton:_modeButton bold:YES];
}

#pragma mark Fonts

- (UIFont *)font:(CGFloat)size bold:(BOOL)bold {
    return [UIFont systemFontOfSize:size weight:bold ? UIFontWeightBold : UIFontWeightRegular];
}

- (void)applyFontToButton:(UIButton *)b bold:(BOOL)bold {
    UIButtonConfiguration *c = b.configuration;
    if (!c) return;
    CGFloat size = (b == _askButton) ? _fontSize + 3 : _fontSize - 1;
    if ([_gridButtons containsObject:b]) size = MIN(_fontSize - 2, 19);
    UIFont *f = [self font:size bold:bold || b == _askButton];
    c.titleTextAttributesTransformer = ^NSDictionary<NSAttributedStringKey, id> *(NSDictionary<NSAttributedStringKey, id> *in) {
        NSMutableDictionary *m = [in mutableCopy];
        m[NSFontAttributeName] = f;
        return m;
    };
    c.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:f.pointSize weight:UIImageSymbolWeightSemibold];
    b.configuration = c;
}

- (void)applyFonts {
    _compCard.fontSize = _fontSize - 1;
    for (UIView *v in _scalable) {
        if ([v isKindOfClass:[UIButton class]]) {
            [self applyFontToButton:(UIButton *)v bold:(v == _modeButton || v == _compButton)];
        } else if ([v isKindOfClass:[UILabel class]]) {
            UILabel *l = (UILabel *)v;
            BOOL title = (l == _resultTitle);
            if (l == _metaInfoLabel) { l.font = [self font:MAX(13, _fontSize - 5) bold:NO]; continue; }
            l.font = [self font:(title ? _fontSize + 2 : _fontSize - 2) bold:title];
        } else if ([v isKindOfClass:[UITextView class]]) {
            UITextView *t = (UITextView *)v;
            if (t == _answer) t.font = [UIFont systemFontOfSize:_fontSize + 1 weight:UIFontWeightMedium];
            else if (t == _think) t.font = [self font:_fontSize - 3 bold:NO];
            else t.font = [self font:_fontSize bold:NO];
        }
    }
}

- (void)fontSmaller { _fontSize = MAX(14, _fontSize - 2); [self saveFont]; }
- (void)fontBigger { _fontSize = MIN(40, _fontSize + 2); [self saveFont]; }
- (void)saveFont {
    [NSUserDefaults.standardUserDefaults setDouble:_fontSize forKey:@"fontSize"];
    [self applyFonts];
}

#pragma mark Input handling

- (NSString *)inputKey { return [NSString stringWithFormat:@"input.%ld", (long)_mode]; }

- (void)loadInputForMode {
    NSString *saved = [NSUserDefaults.standardUserDefaults stringForKey:[self inputKey]];
    _input.text = saved.length ? saved : ModeTemplate(_mode);
    [self refreshHUDFromState];
}

- (void)saveInput {
    [NSUserDefaults.standardUserDefaults setObject:_input.text ?: @"" forKey:[self inputKey]];
}

- (void)textViewDidChange:(UITextView *)textView {
    if (textView == _input) {
        [self saveInput];
        [self refreshHUDFromState];
    }
}

- (void)switchToMode:(TFTMode)m {
    if (_busy) return;
    [self saveInput];
    _mode = m;
    [NSUserDefaults.standardUserDefaults setInteger:m forKey:@"mode"];
    [self rebuildModeMenu];
    [self loadInputForMode];
}

- (void)resetTemplate { _input.text = ModeTemplate(_mode); [self saveInput]; [self refreshHUDFromState]; }
- (void)clearInput { _input.text = @""; [self saveInput]; [_input becomeFirstResponder]; [self refreshHUDFromState]; }
- (void)pasteInput {
    NSString *s = UIPasteboard.generalPasteboard.string;
    if (s.length) { _input.text = s; [self saveInput]; [self refreshHUDFromState]; }
}
- (void)hideKeyboard { [self.view endEditing:YES]; }
- (void)copyAnswer { UIPasteboard.generalPasteboard.string = _answer.text ?: @""; [self flashStatus:@"Đã chép kết quả."]; }
- (void)copyRaw { UIPasteboard.generalPasteboard.string = [_raw copy]; [self flashStatus:@"Đã chép bản gốc của model."]; }

- (void)flashStatus:(NSString *)s {
    _speedLabel.text = s;
    // Thông báo nổi ở đầu màn hình để thấy ngay, tự ẩn sau vài giây.
    static NSInteger token = 0;
    NSInteger my = ++token;
    UILabel *toast = (UILabel *)[self.view viewWithTag:7788];
    if (!toast) {
        toast = [UILabel new];
        toast.tag = 7788;
        toast.numberOfLines = 0;
        toast.textAlignment = NSTextAlignmentCenter;
        toast.textColor = UIColor.whiteColor;
        toast.backgroundColor = [UIColor colorWithRed:0.10 green:0.30 blue:0.65 alpha:0.95];
        toast.layer.cornerRadius = 14;
        toast.clipsToBounds = YES;
        toast.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:toast];
        UILayoutGuide *g = self.view.safeAreaLayoutGuide;
        [NSLayoutConstraint activateConstraints:@[
            [toast.topAnchor constraintEqualToAnchor:g.topAnchor constant:8],
            [toast.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:16],
            [toast.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-16],
        ]];
    }
    toast.font = [UIFont systemFontOfSize:MAX(15, _fontSize - 3) weight:UIFontWeightSemibold];
    toast.text = [NSString stringWithFormat:@"\n%@\n", s];
    toast.alpha = 1;
    [self.view bringSubviewToFront:toast];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (my != token) return;
        [UIView animateWithDuration:0.4 animations:^{ toast.alpha = 0; }];
    });
}

#pragma mark Model loading / download

- (NSURL *)documentsDir {
    return [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
}

- (NSString *)findModelPath {
    NSString *bundled = [NSBundle.mainBundle pathForResource:@"tft-qwen3-0.6b-q8_0" ofType:@"gguf"];
    if (bundled) return bundled;
    NSURL *docs = [self documentsDir];
    NSString *preferred = [docs URLByAppendingPathComponent:kModelFileName].path;
    if ([NSFileManager.defaultManager fileExistsAtPath:preferred]) return preferred;
    NSArray *files = [NSFileManager.defaultManager contentsOfDirectoryAtPath:docs.path error:nil];
    for (NSString *f in files) {
        if ([f.pathExtension.lowercaseString isEqualToString:@"gguf"]) return [docs.path stringByAppendingPathComponent:f];
    }
    return nil;
}

- (void)startLoadingModel {
    NSString *path = [self findModelPath];
    if (!path) {
        _statusLabel.text = @"Chưa có model trong máy. Bấm nút bên dưới để tải (610 MB, chỉ tải 1 lần), hoặc chép file .gguf vào app Tệp › Trên iPhone › TFT Coach rồi mở lại app.";
        _downloadButton.hidden = NO;
        [self updateAskButton];
        return;
    }
    _downloadButton.hidden = YES;
    _statusLabel.text = @"Đang nạp model… (vài giây)";
    _busy = YES;
    [self updateAskButton];
    dispatch_async(_queue, ^{
        char err[256] = {0};
        BOOL gpu = YES;
        tft_engine *e = tft_engine_load(path.fileSystemRepresentation, 99, 2048, err, sizeof err);
        if (!e) {
            gpu = NO;
            e = tft_engine_load(path.fileSystemRepresentation, 0, 2048, err, sizeof err);
        }
        NSString *msg = [NSString stringWithUTF8String:err] ?: @"";
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_busy = NO;
            self->_engine = e;
            self->_usingGPU = gpu;
            if (e) {
                self->_statusLabel.text = gpu ? @"Model sẵn sàng (chạy bằng GPU)." : @"Model sẵn sàng (chạy bằng CPU).";
            } else {
                self->_statusLabel.text = [NSString stringWithFormat:@"Lỗi nạp model: %@", msg];
                self->_downloadButton.hidden = NO;
            }
            [self updateAskButton];
        });
    });
}

- (void)downloadModel {
    if (_session) return;
    _downloadButton.enabled = NO;
    _progress.hidden = NO;
    _progress.progress = 0;
    _statusLabel.text = @"Đang tải model… Giữ app mở, không khoá màn hình.";
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
    cfg.timeoutIntervalForResource = 60 * 60;
    _session = [NSURLSession sessionWithConfiguration:cfg delegate:self delegateQueue:NSOperationQueue.mainQueue];
    [[_session downloadTaskWithURL:[NSURL URLWithString:kModelURL]] resume];
    [UIApplication sharedApplication].idleTimerDisabled = YES;
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)downloadTask didWriteData:(int64_t)bytesWritten totalBytesWritten:(int64_t)total totalBytesExpectedToWrite:(int64_t)expected {
    if (expected <= 0) expected = kModelBytes;
    _progress.progress = (float)total / (float)expected;
    _statusLabel.text = [NSString stringWithFormat:@"Đang tải model… %.0f / %.0f MB", total / 1048576.0, expected / 1048576.0];
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)downloadTask didFinishDownloadingToURL:(NSURL *)location {
    NSHTTPURLResponse *resp = (NSHTTPURLResponse *)downloadTask.response;
    NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:location.path error:nil];
    long long size = [attrs fileSize];
    if (resp.statusCode != 200 || size < 100 * 1024 * 1024) {
        _statusLabel.text = [NSString stringWithFormat:@"Tải lỗi (mã %ld). Thử lại sau.", (long)resp.statusCode];
        return;
    }
    NSURL *dest = [[self documentsDir] URLByAppendingPathComponent:kModelFileName];
    [NSFileManager.defaultManager removeItemAtURL:dest error:nil];
    NSError *err = nil;
    if (![NSFileManager.defaultManager moveItemAtURL:location toURL:dest error:&err]) {
        _statusLabel.text = [NSString stringWithFormat:@"Không lưu được model: %@", err.localizedDescription];
    }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    [UIApplication sharedApplication].idleTimerDisabled = NO;
    [_session finishTasksAndInvalidate];
    _session = nil;
    _progress.hidden = YES;
    _downloadButton.enabled = YES;
    if (error) {
        _statusLabel.text = [NSString stringWithFormat:@"Tải lỗi: %@. Bấm tải lại.", error.localizedDescription];
        return;
    }
    if ([self findModelPath]) [self startLoadingModel];
}

#pragma mark Generation

- (void)updateAskButton {
    UIButtonConfiguration *c = _askButton.configuration;
    if (_busy && _engine) {
        c.title = @"DỪNG";
        c.image = [UIImage systemImageNamed:@"stop.circle.fill"];
        c.baseBackgroundColor = UIColor.systemRedColor;
    } else {
        c.title = @"HỎI MODEL";
        c.image = [UIImage systemImageNamed:@"brain.head.profile"];
        c.baseBackgroundColor = UIColor.systemBlueColor;
    }
    _askButton.configuration = c;
    _askButton.enabled = (_engine != NULL);
    [self applyFontToButton:_askButton bold:YES];
}

- (void)appBackground {
    atomic_store(&_stop, true);
}

- (void)askTapped {
    if (!_engine) return;
    if (_busy) { atomic_store(&_stop, true); return; }
    NSString *question = [_input.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (question.length == 0) { [self flashStatus:@"Hãy nhập nội dung trước."]; return; }
    [self hideKeyboard];
    [self saveInput];

    _busy = YES;
    atomic_store(&_stop, false);
    [_raw setString:@""];
    _answer.text = @"Đang nghĩ…";
    _think.text = @"";
    _speedLabel.text = @"";
    [self updateAskButton];

    NSString *sys = (_mode == TFTModeKnowledge) ? kSystemKnowledge : kSystemDecision;
    NSString *promptToSend = question;
    if (_mode == TFTModePlan || _mode == TFTModeEconomy || _mode == TFTModeAugment) {
        char injected[8192];
        tft_comp_inject_into_prompt([self currentPreset], question.UTF8String, injected, sizeof(injected));
        if (injected[0]) promptToSend = [NSString stringWithUTF8String:injected];
    }
    int maxTok = ModeMaxTokens(_mode);
    BOOL knowledge = (_mode == TFTModeKnowledge);
    tft_engine *engine = _engine;
    CFTypeRef ctx = CFBridgingRetain(self);

    dispatch_async(_queue, ^{
        char err[256] = {0};
        double tps = 0;
        NSDate *t0 = [NSDate date];
        int n = tft_engine_generate(engine, sys.UTF8String, promptToSend.UTF8String, maxTok, 0.2f, OnPiece, (void *)ctx, &tps, err, sizeof err);
        double elapsed = -[t0 timeIntervalSinceNow];
        NSString *errMsg = [NSString stringWithUTF8String:err] ?: @"";
        CoachViewController *me = CFBridgingRelease(ctx);
        dispatch_async(dispatch_get_main_queue(), ^{
            me->_lastElapsedSecs = elapsed;
            [me finishWithTokens:n speed:tps error:errMsg knowledge:knowledge];
        });
    });
}

static bool OnPiece(const char *utf8, void *user) {
    CoachViewController *me = (__bridge CoachViewController *)user;
    NSString *piece = [NSString stringWithUTF8String:utf8];
    if (piece) {
        dispatch_async(dispatch_get_main_queue(), ^{ [me appendPiece:piece]; });
    }
    return !atomic_load(&me->_stop);
}

// Splits raw model output into (thinking, answer).
- (void)splitRaw:(NSString *)raw think:(NSString **)think answer:(NSString **)answer {
    NSString *t = @"", *a = raw;
    NSRange open = [raw rangeOfString:@"<think>"];
    NSRange close = [raw rangeOfString:@"</think>"];
    if (close.location != NSNotFound) {
        NSUInteger start = open.location != NSNotFound ? NSMaxRange(open) : 0;
        if (close.location >= start) t = [raw substringWithRange:NSMakeRange(start, close.location - start)];
        a = [raw substringFromIndex:NSMaxRange(close)];
    } else if (open.location != NSNotFound) {
        t = [raw substringFromIndex:NSMaxRange(open)];
        a = @"";
    }
    NSCharacterSet *ws = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    *think = [t stringByTrimmingCharactersInSet:ws];
    *answer = [a stringByTrimmingCharactersInSet:ws];
}

- (void)appendPiece:(NSString *)piece {
    [_raw appendString:piece];
    NSString *t, *a;
    [self splitRaw:_raw think:&t answer:&a];
    _think.text = t;
    _answer.text = a.length ? a : @"Đang nghĩ…";
}

- (void)finishWithTokens:(int)n speed:(double)tps error:(NSString *)err knowledge:(BOOL)knowledge {
    _busy = NO;
    [self updateAskButton];
    if (n < 0) {
        _answer.text = [NSString stringWithFormat:@"Lỗi: %@", err];
        return;
    }
    NSString *t, *a;
    [self splitRaw:_raw think:&t answer:&a];
    _think.text = t.length ? t : @"(không có)";

    NSString *compactDecision = a;
    if (!knowledge) {
        NSRange l = [a rangeOfString:@"{"];
        NSRange r = [a rangeOfString:@"}" options:NSBackwardsSearch];
        NSDictionary *obj = nil;
        if (l.location != NSNotFound && r.location != NSNotFound && r.location > l.location) {
            NSString *json = [a substringWithRange:NSMakeRange(l.location, r.location - l.location + 1)];
            char cbuf[512];
            tft_format_compact_decision_line(&_parsed, json.UTF8String, cbuf, sizeof(cbuf));
            if (cbuf[0]) compactDecision = [NSString stringWithUTF8String:cbuf];

            id parsed = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            if ([parsed isKindOfClass:[NSDictionary class]]) obj = parsed;
        }
        if (obj) a = SummaryFromJSON(obj);
    }
    _lastThink = t;
    _lastDecision = compactDecision;
    [self refreshHUDFromState];
    _answer.text = a.length ? a : @"(Model không trả lời — thử lại hoặc rút gọn nội dung.)";
    BOOL stopped = atomic_load(&_stop);
    _speedLabel.text = [NSString stringWithFormat:@"%@%d token · %.1f token/giây · %@", stopped ? @"Đã dừng · " : @"", n, tps, _usingGPU ? @"GPU" : @"CPU"];
}

#pragma mark - HUD, PiP, Predictor & Hook Bridge

- (NSString *)predictorStatePath {
    return [[[self documentsDir] URLByAppendingPathComponent:@"tft_coach_state.json"] path];
}

- (void)savePredictorState {
    NSString *p = [self predictorStatePath];
    if (p) tft_predictor_save(&_predictor, p.UTF8String);
}

- (void)requestNotificationPermission {
    UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
    [center requestAuthorizationWithOptions:(UNAuthorizationOptionAlert | UNAuthorizationOptionSound)
                        completionHandler:^(BOOL granted, NSError *err) {
        (void)granted; (void)err;
    }];
}

- (void)toggleAlerts {
    _alertsEnabled = !_alertsEnabled;
    [NSUserDefaults.standardUserDefaults setBool:_alertsEnabled forKey:@"alertsEnabled"];
    UIButtonConfiguration *c = _alertButton.configuration;
    c.title = _alertsEnabled ? @"Báo: Bật" : @"Báo: Tắt";
    c.image = [UIImage systemImageNamed:(_alertsEnabled ? @"bell.badge.fill" : @"bell.slash")];
    _alertButton.configuration = c;
    [self applyFontToButton:_alertButton bold:NO];
    if (_alertsEnabled) {
        [self requestNotificationPermission];
        [self flashStatus:@"Đã bật thông báo real-time giữ vàng / roll."];
    } else {
        [self flashStatus:@"Đã tắt thông báo real-time."];
    }
}

- (void)maybeDispatchRealTimeAlert {
    if (!_alertsEnabled || !_parsed.valid) return;
    NSString *key = [NSString stringWithFormat:@"%d-%d:%d:%@",
                     _parsed.stage_major, _parsed.stage_minor,
                     (int)_lastAdvice.action, U(_lastAdvice.shop_hits)];
    if ([key isEqualToString:_lastAlertKey]) return;
    _lastAlertKey = key;

    BOOL hasShopHit = (_lastAdvice.shop_hits[0] != '\0');
    BOOL shouldPop = _lastAdvice.is_urgent || hasShopHit || _lastAdvice.action != TFT_ECON_SAVE;
    if (!shouldPop) return;

    if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) {
        UINotificationFeedbackGenerator *gen = [UINotificationFeedbackGenerator new];
        [gen notificationOccurred:(_lastAdvice.is_urgent ? UINotificationFeedbackTypeWarning : UINotificationFeedbackTypeSuccess)];
    }

    UNMutableNotificationContent *content = [UNMutableNotificationContent new];
    content.title = [NSString stringWithFormat:@"TFT Coach · %@", U(_lastAdvice.comp_name)];
    if (hasShopHit) {
        content.body = [NSString stringWithFormat:@"%@\n🎯 Shop có: %@", U(_lastAdvice.alert_line), U(_lastAdvice.shop_hits)];
    } else {
        content.body = [NSString stringWithFormat:@"%@\n%@", U(_lastAdvice.alert_line), U(_lastAdvice.detail_reason)];
    }
    content.sound = UNNotificationSound.defaultSound;

    UNTimeIntervalNotificationTrigger *trig = [UNTimeIntervalNotificationTrigger triggerWithTimeInterval:0.1 repeats:NO];
    UNNotificationRequest *req = [UNNotificationRequest requestWithIdentifier:@"tftcoach.realtime.econ"
                                                                      content:content
                                                                      trigger:trig];
    [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:req withCompletionHandler:nil];
}

- (void)refreshHUDFromState {
    NSString *rawText = _input.text ?: @"";
    _parsed = tft_parse_state_text(rawText.UTF8String);
    if (_parsed.valid) {
        tft_predictor_eval_round(&_predictor, &_parsed);
    }

    const tft_comp_preset *comp = [self currentPreset];
    _lastAdvice = tft_advise_economy(comp, &_parsed, rawText.UTF8String);

    NSMutableString *banner = [NSMutableString stringWithFormat:@"%@\n%@",
                               U(_lastAdvice.alert_line), U(_lastAdvice.detail_reason)];
    if (_lastAdvice.shop_hits[0]) {
        [banner appendFormat:@"\n🎯 Shop có tướng đội mẫu: %@", U(_lastAdvice.shop_hits)];
    }
    _econBanner.text = banner;
    if (_lastAdvice.action == TFT_ECON_ROLL_ALLIN || _lastAdvice.action == TFT_ECON_ROLL_SLOW) {
        _econBanner.backgroundColor = [UIColor colorWithRed:0.95 green:0.45 blue:0.20 alpha:0.22];
    } else if (_lastAdvice.action == TFT_ECON_LEVEL) {
        _econBanner.backgroundColor = [UIColor colorWithRed:0.25 green:0.55 blue:0.95 alpha:0.22];
    } else {
        _econBanner.backgroundColor = [UIColor colorWithRed:0.20 green:0.75 blue:0.45 alpha:0.18];
    }

    char hudBuf[2400];
    tft_format_hud_text_full(&_predictor, &_parsed, _lastElapsedSecs,
                             _lastAdvice.alert_line, _lastAdvice.shop_hits,
                             _lastThink.UTF8String, _lastDecision.UTF8String,
                             hudBuf, sizeof(hudBuf));
    [_hudPreview updateWithHUDText:[NSString stringWithUTF8String:hudBuf]];
    [_pip refreshFrame];
    [self maybeDispatchRealTimeAlert];
}

- (void)updatePiPButton:(BOOL)active {
    UIButtonConfiguration *c = _pipButton.configuration;
    c.title = active ? @"Tắt HUD nổi" : @"HUD nổi";
    c.image = [UIImage systemImageNamed:active ? @"pip.exit" : @"pip.enter"];
    _pipButton.configuration = c;
    [self applyFontToButton:_pipButton bold:NO];
    if (active) [self flashStatus:@"Đã bật HUD nổi — giờ chuyển sang game TFT, khung nổi sẽ đi theo."];
}

- (void)togglePiP {
    if (_pip.isActive) {
        [_pip stopPiP];
        [self updatePiPButton:NO];
        return;
    }
    [self refreshHUDFromState];
    NSError *err = nil;
    if ([_pip startPiPWithError:&err]) {
        [self flashStatus:@"Đang bật HUD nổi…"];
    } else {
        [self flashStatus:err.localizedDescription ?: @"Không bật được PiP trên máy này."];
    }
}

- (void)recordRoundWon {
    _parsed = tft_parse_state_text(_input.text.UTF8String ?: "");
    tft_predictor_record_round(&_predictor, &_parsed, true);
    [self savePredictorState];
    [self refreshHUDFromState];
    [self flashStatus:@"Đã ghi: thắng vòng (đã cập nhật Model dự đoán)."];
}

- (void)recordRoundLost {
    _parsed = tft_parse_state_text(_input.text.UTF8String ?: "");
    tft_predictor_record_round(&_predictor, &_parsed, false);
    [self savePredictorState];
    [self refreshHUDFromState];
    [self flashStatus:@"Đã ghi: thua vòng (đã cập nhật Model dự đoán)."];
}

- (void)recordMatchTapped {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Ghi kết quả trận"
                                                              message:@"Nhập hạng (1–8) và thay đổi LP (vd: +21 hoặc -13) để Model học Top 4."
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Hạng (1 - 8)";
        tf.keyboardType = UIKeyboardTypeNumberPad;
    }];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"LP (+/- vd: 21 hoặc -13)";
        tf.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"Lưu trận" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
        (void)act;
        int place = [ac.textFields[0].text intValue];
        int delta = [ac.textFields[1].text intValue];
        if (place < 1 || place > 8) {
            [self flashStatus:@"Hạng phải từ 1 đến 8."];
            return;
        }
        self->_parsed = tft_parse_state_text(self->_input.text.UTF8String ?: "");
        tft_predictor_record_match(&self->_predictor, &self->_parsed, place, delta);
        [self savePredictorState];
        [self refreshHUDFromState];
        [self flashStatus:[NSString stringWithFormat:@"Đã lưu #%d (%+d LP) · Model #%d.", place, delta, self->_predictor.model_version]];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Đặt Rank / LP" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
        (void)act;
        [self editRankTapped];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)editRankTapped {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Cập nhật Rank & LP"
                                                              message:nil
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Rank (vd: Bronze I)";
        tf.text = [NSString stringWithUTF8String:self->_predictor.rank_name];
    }];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"LP hiện tại (vd: 62)";
        tf.text = [NSString stringWithFormat:@"%d", self->_predictor.lp];
        tf.keyboardType = UIKeyboardTypeNumberPad;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
        (void)act;
        NSString *r = [ac.textFields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        int lp = [ac.textFields[1].text intValue];
        tft_predictor_set_rank(&self->_predictor, r.UTF8String, lp);
        [self savePredictorState];
        [self refreshHUDFromState];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)pollHookTick {
    tft_hook_refresh_from_provider();
    tft_live_snapshot snap;
    if (!tft_hook_poll_snapshot(&snap, &_lastHookSeq)) return;

    if (snap.has_lp && snap.rank_name[0]) {
        tft_predictor_set_rank(&_predictor, snap.rank_name, snap.lp);
        [self savePredictorState];
    }
    char promptBuf[4096];
    tft_hook_build_prompt(&snap, promptBuf, sizeof(promptBuf));
    if (promptBuf[0]) {
        _input.text = [NSString stringWithUTF8String:promptBuf];
        [self saveInput];
        [self refreshHUDFromState];
        if (_engine && !_busy) {
            [self askTapped];
        }
    }
}

#pragma mark Info

- (void)showInfo {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"TFT Coach"
        message:@"Model TFT-Qwen3-0.6B (TFT Set 19, patch 19.1) chạy hoàn toàn trên iPhone, không cần mạng.\n\n• Bấm “HUD nổi (PiP)” để ghim bảng tóm tắt nổi khi chuyển sang TFT.\n• Dùng “Thắng / Thua / Ghi trận” để huấn luyện model online dự đoán Top 4 & thắng vòng và theo dõi LP.\n• Hỗ trợ gắn provider hook dữ liệu game qua tft_hook_bridge.h.\n\nModel: github.com/34306/LLM_TFT (Apache-2.0). Dự án không chính thức, không liên quan Riot Games."
        preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end

#pragma mark - App delegate

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[CoachViewController new]];
    nav.navigationBar.prefersLargeTitles = NO;
    self.window.rootViewController = nav;
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
