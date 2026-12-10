// TFT Coach — chạy model TFT-Qwen3-0.6B ngay trên iPhone bằng llama.cpp (Metal).
#import <UIKit/UIKit.h>
#import <UserNotifications/UserNotifications.h>
#import <stdatomic.h>
#import "tft_comp_advisor.h"
#import "tft_engine.h"
#import "tft_hook_bridge.h"
#import "tft_hud_overlay.h"
#import "tft_pip_overlay.h"
#import "tft_predictor.h"

static NSString *const kModelFileName = @"tft-qwen3-0.6b-q8_0.gguf";
static NSString *const kModelURL = @"https://media.githubusercontent.com/media/34306/LLM_TFT/main/gguf/tft-qwen3-0.6b-q8_0.gguf";
static const long long kModelBytes = 639447008LL;

static NSString *const kSystemDecision = @"Bạn là huấn luyện viên TFT Set 19 cấp Thách Đấu, điều khiển tool tự chơi. Đọc trạng thái và chỉ trả lời đúng một object JSON theo yêu cầu.";
static NSString *const kSystemKnowledge = @"Bạn là chuyên gia TFT Set 19. Trả lời ngắn gọn, chính xác bằng tiếng Việt.";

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
        NSString *compId = [ud stringForKey:@"selectedCompId"];
        _compIndex = tft_comp_find_by_id(compId.UTF8String);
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

    _pipButton = [self smallButton:@"HUD nổi (PiP)" icon:@"pip.enter" action:@selector(togglePiP)];
    _alertButton = [self smallButton:(_alertsEnabled ? @"Báo: BẬT" : @"Báo: TẮT")
                                icon:(_alertsEnabled ? @"bell.badge.fill" : @"bell.slash")
                              action:@selector(toggleAlerts)];
    UIStackView *hudTools = [[UIStackView alloc] initWithArrangedSubviews:@[
        _pipButton,
        _alertButton,
        [self smallButton:@"Thắng" icon:@"checkmark.circle" action:@selector(recordRoundWon)],
        [self smallButton:@"Thua" icon:@"xmark.circle" action:@selector(recordRoundLost)],
        [self smallButton:@"Ghi trận" icon:@"flag.checkered" action:@selector(recordMatchTapped)],
    ]];
    hudTools.axis = UILayoutConstraintAxisHorizontal;
    hudTools.distribution = UIStackViewDistributionFillEqually;
    hudTools.spacing = 6;
    [_stack addArrangedSubview:hudTools];

    // Target comp template menu
    UIButtonConfiguration *cc = [UIButtonConfiguration grayButtonConfiguration];
    cc.imagePadding = 8;
    cc.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    _compButton = [UIButton buttonWithConfiguration:cc primaryAction:nil];
    _compButton.showsMenuAsPrimaryAction = YES;
    _compButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    [_scalable addObject:_compButton];
    [_stack addArrangedSubview:_compButton];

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

    [self rebuildCompMenu];
    [self rebuildModeMenu];
    [self loadInputForMode];
    [self applyFonts];
    [self updateAskButton];
    [self refreshHUDFromState];

    if (_alertsEnabled) [self requestNotificationPermission];

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(appBackground) name:UIApplicationDidEnterBackgroundNotification object:nil];

    __weak typeof(self) weakSelf = self;
    _hookTimer = [NSTimer scheduledTimerWithTimeInterval:0.75 repeats:YES block:^(NSTimer *t) {
        (void)t;
        [weakSelf pollHookTick];
    }];

    [self startLoadingModel];
}

- (void)rebuildCompMenu {
    NSMutableArray *actions = [NSMutableArray array];
    __weak typeof(self) weakSelf = self;
    int count = tft_comp_count();
    for (int i = 0; i < count; i++) {
        const tft_comp_preset *p = tft_comp_get(i);
        NSString *title = [NSString stringWithFormat:@"%s (%s)", p->name, p->style_label];
        UIAction *a = [UIAction actionWithTitle:title
                                          image:[UIImage systemImageNamed:@"person.3.sequence"]
                                     identifier:nil
                                        handler:^(__kindof UIAction *action) {
            (void)action;
            [weakSelf switchToComp:i];
        }];
        a.state = (i == _compIndex) ? UIMenuElementStateOn : UIMenuElementStateOff;
        [actions addObject:a];
    }
    _compButton.menu = [UIMenu menuWithTitle:@"Chọn đội hình mẫu" children:actions];
    const tft_comp_preset *cur = tft_comp_get(_compIndex);
    UIButtonConfiguration *c = _compButton.configuration;
    c.title = [NSString stringWithFormat:@"Đội mẫu: %s  ▾", cur->name];
    c.image = [UIImage systemImageNamed:@"sparkles.rectangle.stack"];
    _compButton.configuration = c;
    [self applyFontToButton:_compButton bold:YES];
}

- (void)switchToComp:(int)idx {
    _compIndex = idx;
    const tft_comp_preset *p = tft_comp_get(_compIndex);
    [NSUserDefaults.standardUserDefaults setObject:[NSString stringWithUTF8String:p->id] forKey:@"selectedCompId"];
    [self rebuildCompMenu];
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
    UIFont *f = [self font:(b == _askButton ? _fontSize + 3 : _fontSize - 1) bold:bold || b == _askButton];
    c.titleTextAttributesTransformer = ^NSDictionary<NSAttributedStringKey, id> *(NSDictionary<NSAttributedStringKey, id> *in) {
        NSMutableDictionary *m = [in mutableCopy];
        m[NSFontAttributeName] = f;
        return m;
    };
    c.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:f.pointSize weight:UIImageSymbolWeightSemibold];
    b.configuration = c;
}

- (void)applyFonts {
    for (UIView *v in _scalable) {
        if ([v isKindOfClass:[UIButton class]]) {
            [self applyFontToButton:(UIButton *)v bold:(v == _modeButton || v == _compButton)];
        } else if ([v isKindOfClass:[UILabel class]]) {
            UILabel *l = (UILabel *)v;
            BOOL title = (l == _resultTitle);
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
        tft_comp_inject_into_prompt(tft_comp_get(_compIndex), question.UTF8String, injected, sizeof(injected));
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
    c.title = _alertsEnabled ? @"Báo: BẬT" : @"Báo: TẮT";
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
    NSString *key = [NSString stringWithFormat:@"%d-%d:%d:%s",
                     _parsed.stage_major, _parsed.stage_minor,
                     (int)_lastAdvice.action, _lastAdvice.shop_hits];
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
    content.title = [NSString stringWithFormat:@"TFT Coach · %s", _lastAdvice.comp_name];
    if (hasShopHit) {
        content.body = [NSString stringWithFormat:@"%s\n🎯 Shop có: %s", _lastAdvice.alert_line, _lastAdvice.shop_hits];
    } else {
        content.body = [NSString stringWithFormat:@"%s\n%s", _lastAdvice.alert_line, _lastAdvice.detail_reason];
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

    const tft_comp_preset *comp = tft_comp_get(_compIndex);
    _lastAdvice = tft_advise_economy(comp, &_parsed, rawText.UTF8String);

    NSMutableString *banner = [NSMutableString stringWithFormat:@"%s\n%s",
                               _lastAdvice.alert_line, _lastAdvice.detail_reason];
    if (_lastAdvice.shop_hits[0]) {
        [banner appendFormat:@"\n🎯 Shop có tướng đội mẫu: %s", _lastAdvice.shop_hits];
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

- (void)togglePiP {
    if (_pip.isActive) {
        [_pip stopPiP];
        UIButtonConfiguration *c = _pipButton.configuration;
        c.title = @"HUD nổi (PiP)";
        _pipButton.configuration = c;
        [self applyFontToButton:_pipButton bold:NO];
        return;
    }
    NSError *err = nil;
    if ([_pip startPiPWithError:&err]) {
        UIButtonConfiguration *c = _pipButton.configuration;
        c.title = @"Tắt HUD nổi";
        _pipButton.configuration = c;
        [self applyFontToButton:_pipButton bold:NO];
        [self flashStatus:@"Đã bật HUD nổi (PiP) — có thể chuyển sang game TFT."];
    } else {
        [self flashStatus:err.localizedDescription ?: @"Không bật được PiP trên thiết bị này."];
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
