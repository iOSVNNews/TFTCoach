// TFT Coach — chạy model TFT-Qwen3-0.6B ngay trên iPhone bằng llama.cpp (Metal).
#import <UIKit/UIKit.h>
#import <UserNotifications/UserNotifications.h>
#import <stdatomic.h>
#import <objc/runtime.h>
#import "tft_comp_advisor.h"
#import "tft_engine.h"
#import "tft_coach_screen.h"
#import "tft_screen_link.h"
#import "tft_brand.h"
#import "tft_cloud_ai.h"
#import "tft_comp_builder.h"
#import "tft_item_vision.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "tft_comp_views.h"
#import "tft_lang.h"
#import "tft_hook_bridge.h"
#import "tft_meta_store.h"
#import "tft_hud_overlay.h"
#import "tft_pip_overlay.h"
#import "tft_predictor.h"

static NSString *const kModelFileName = @"tft-qwen3-0.6b-q8_0.gguf";
// Model nằm trong Release "model" của repo github.com/iOSVNNews/TFTCoach.
// Nguồn tải model. Đầu danh sách: file .gguf bất kỳ trong Release "model" của repo TFTCoach (tìm qua API lúc bấm tải).
static NSArray<NSString *> *gModelURLs;
static NSArray<NSString *> *ModelURLs(void) {
    return gModelURLs ?: @[@"https://github.com/iOSVNNews/TFTCoach/releases/download/model/tft-qwen3-0.6b-q8_0.gguf"];
}
static const long long kModelBytes = 639447008LL;

static NSString *const kSystemDecision = @"Bạn là huấn luyện viên TFT Set 19 cấp Thách Đấu, điều khiển tool tự chơi. Đọc trạng thái và chỉ trả lời đúng một object JSON theo yêu cầu.";
static NSString *const kSystemKnowledge = @"Bạn là chuyên gia TFT Set 19. Trả lời ngắn gọn, chính xác bằng tiếng Việt.";
static NSString *const kSystemKnowledgeEN = @"You are a TFT Set 19 expert. Answer briefly and accurately in English.";

// Model dùng chung cho mọi màn hình (không nạp lại khi đổi ngôn ngữ).
static tft_engine *gEngine = NULL;
static BOOL gUsingGPU = NO;
// iOS không cho dùng GPU khi app ở nền. Lúc đang Live (người chơi ở trong game), AI chạy bằng CPU
// với bản model thứ hai (cùng file, nạp kiểu mmap nên tốn ít RAM thêm). Chỉ truy cập trên hàng đợi AI.
static tft_engine *gEngineCPU = NULL;

// Một lần chạy AI từ màn hình Coach theo cấp.
@interface TFTGenJob : NSObject
@property (nonatomic, strong) NSMutableString *raw;
@property (nonatomic, copy) void (^update)(NSString *text, BOOL done);
@property (atomic) BOOL cancelled;   // dừng khi app xuống nền mà job đang chạy GPU
@property (nonatomic) BOOL gpu;
@end
@implementation TFTGenJob
@end

static NSString *StripThink(NSString *raw) {
    NSRange close = [raw rangeOfString:@"</think>"];
    if (close.location != NSNotFound) raw = [raw substringFromIndex:NSMaxRange(close)];
    else if ([raw rangeOfString:@"<think>"].location != NSNotFound) return @"";
    return [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static bool OnJobPiece(const char *utf8, void *user) {
    TFTGenJob *job = (__bridge TFTGenJob *)user;
    NSString *piece = [NSString stringWithUTF8String:utf8];
    if (piece) dispatch_async(dispatch_get_main_queue(), ^{
        [job.raw appendString:piece];
        NSString *a = StripThink(job.raw);
        if (job.update) job.update(a.length ? a : TFTL(@"Đang nghĩ…", @"Thinking…"), NO);
    });
    return !job.cancelled;
}

// Chuỗi C (UTF-8) → NSString. Không dùng %s trong stringWithFormat: iOS đọc %s theo bảng mã MacRoman
// nên tiếng Việt bị vỡ thành ký tự lạ (lỗi font).
static NSString *U(const char *s) {
    if (!s) return @"";
    return [NSString stringWithUTF8String:s] ?: @"";
}

#pragma mark - Icon style

static const void *kAccentKey = &kAccentKey;

// Màu nhấn cho từng biểu tượng (SF Symbols dạng đặc, tô 2 lớp màu).
static UIColor *AccentForIcon(NSString *icon) {
    NSDictionary<NSString *, UIColor *> *m = @{
        @"rectangle.on.rectangle": [UIColor colorWithRed:0.22 green:0.62 blue:0.98 alpha:1],
        @"bell.fill": [UIColor colorWithRed:1.00 green:0.55 blue:0.20 alpha:1],
        @"bell.slash.fill": [UIColor colorWithRed:0.50 green:0.53 blue:0.60 alpha:1],
        @"checkmark": [UIColor colorWithRed:0.20 green:0.78 blue:0.45 alpha:1],
        @"xmark": [UIColor colorWithRed:0.95 green:0.30 blue:0.35 alpha:1],
        @"chart.bar.fill": [UIColor colorWithRed:0.98 green:0.72 blue:0.20 alpha:1],
        @"square.grid.2x2.fill": [UIColor colorWithRed:0.58 green:0.40 blue:0.98 alpha:1],
        @"arrow.clockwise": [UIColor colorWithRed:0.15 green:0.72 blue:0.70 alpha:1],
        @"arrow.down": [UIColor colorWithRed:0.22 green:0.62 blue:0.98 alpha:1],
        @"doc.text.fill": [UIColor colorWithRed:0.40 green:0.55 blue:0.95 alpha:1],
        @"doc.on.clipboard.fill": [UIColor colorWithRed:0.25 green:0.70 blue:0.60 alpha:1],
        @"trash.fill": [UIColor colorWithRed:0.92 green:0.35 blue:0.38 alpha:1],
        @"doc.on.doc.fill": [UIColor colorWithRed:0.40 green:0.55 blue:0.95 alpha:1],
        @"curlybraces": [UIColor colorWithRed:0.65 green:0.45 blue:0.95 alpha:1],
        @"sparkle": [UIColor colorWithRed:0.58 green:0.40 blue:0.98 alpha:1],
        @"brain": [UIColor colorWithRed:0.90 green:0.40 blue:0.70 alpha:1],
        @"square.and.arrow.down.fill": [UIColor colorWithRed:0.18 green:0.72 blue:0.62 alpha:1],
        @"hammer.fill": [UIColor colorWithRed:0.98 green:0.48 blue:0.30 alpha:1],
    };
    return m[icon] ?: [UIColor colorWithRed:0.55 green:0.75 blue:1.0 alpha:1];
}

// Nút kiểu thẻ tối: nền nhẹ theo màu nhấn, viền mảnh, biểu tượng màu.
static UIButtonConfiguration *CardConfig(NSString *title, NSString *icon, UIColor *accent) {
    UIButtonConfiguration *c = [UIButtonConfiguration plainButtonConfiguration];
    c.title = title;
    c.baseForegroundColor = [UIColor colorWithWhite:0.94 alpha:1];
    UIBackgroundConfiguration *bg = [UIBackgroundConfiguration clearConfiguration];
    bg.backgroundColor = [UIColor colorWithRed:0.10 green:0.11 blue:0.16 alpha:1];
    bg.cornerRadius = 16;
    bg.strokeColor = [UIColor colorWithWhite:1 alpha:0.07];
    bg.strokeWidth = 1;
    c.background = bg;
    return c;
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
        case TFTModePlan: return TFTL(@"Kế hoạch vòng", @"Round plan");
        case TFTModeEconomy: return TFTL(@"Kinh tế: save / level / roll", @"Economy: save / level / roll");
        case TFTModeAugment: return TFTL(@"Chọn lõi (augment)", @"Pick augment");
        case TFTModeItem: return TFTL(@"Ai cầm đồ", @"Who gets the item");
        case TFTModeKnowledge: return TFTL(@"Hỏi đáp kiến thức", @"Knowledge Q&A");
        default: return @"";
    }
}

static NSString *ModeIcon(TFTMode m) {
    switch (m) {
        case TFTModePlan: return @"list.bullet.rectangle.fill";
        case TFTModeEconomy: return @"dollarsign.circle.fill";
        case TFTModeAugment: return @"sparkles";
        case TFTModeItem: return @"shield.lefthalf.filled";
        case TFTModeKnowledge: return @"questionmark.bubble.fill";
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
        if (a.count == 0) return TFTL(@"(không)", @"(none)");
        NSMutableArray *parts = [NSMutableArray array];
        for (id x in a) [parts addObject:[x description]];
        return [parts componentsJoinedByString:@", "];
    }
    if (v == nil || v == [NSNull null]) return TFTL(@"(không)", @"(none)");
    NSString *s = [v description];
    return s.length ? s : TFTL(@"(không)", @"(none)");
}

static NSString *ActionText(NSString *a) {
    NSString *k = a.lowercaseString;
    if ([k isEqualToString:@"save"]) return TFTL(@"TIẾT KIỆM — giữ vàng lấy lãi", @"SAVE — keep gold for interest");
    if ([k isEqualToString:@"level"]) return TFTL(@"LÊN CẤP — mua XP", @"LEVEL — buy XP");
    if ([k isEqualToString:@"roll"]) return TFTL(@"ROLL — đổi shop tìm tướng", @"ROLL — reroll the shop");
    return a;
}

// Turns the model's JSON into easy-to-read Vietnamese lines.
static NSString *SummaryFromJSON(NSDictionary *d) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSArray *order = @[@"action", @"pick", @"holder", @"carry", @"buy", @"sell", @"in", @"out", @"front", @"items"];
    NSDictionary *labels = @{
        @"action": TFTL(@"Hành động", @"Action"), @"pick": TFTL(@"Chọn lõi số", @"Pick augment #"), @"holder": TFTL(@"Đưa đồ cho", @"Give item to"),
        @"carry": TFTL(@"Carry chính", @"Main carry"), @"buy": TFTL(@"Mua", @"Buy"), @"sell": TFTL(@"Bán", @"Sell"), @"in": TFTL(@"Đưa vào sân", @"Put on board"),
        @"out": TFTL(@"Rút về hàng chờ", @"Bench"), @"front": TFTL(@"Hàng trước", @"Frontline"), @"items": TFTL(@"Ghép đồ", @"Items")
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
                [lines addObject:[NSString stringWithFormat:TFTL(@"%@: (không)", @"%@: (none)"), label]];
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

@interface CoachViewController : UIViewController <UITextViewDelegate, NSURLSessionDownloadDelegate, UIDocumentPickerDelegate>
- (void)attachBubbleToWindow:(UIWindow *)window;
- (TFTPiPOverlayController *)pipRef;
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
    TFTLiveHUDView *_hudPreview;
    TFTCompGuide *_guide;
    NSInteger _hudLevel;
    TFTFloatingBubble *_bubble;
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
    NSString *_hudAIText;        // câu hướng dẫn ngắn mới nhất của AI (hiện trên HUD/PiP)
    NSString *_lastAIKey;        // đội + cấp + trạng thái lần AI tự chạy gần nhất
    NSTimer *_autoAITimer;
    TFTGenJob *_currentJob;
    BOOL _autoPiPTried;
    NSInteger _gameWins, _gameLosses;     // thắng/thua vòng trong trận đang chơi (Live tự ghi)
    NSString *_lastResultRound;
    BOOL _placementSaved;
    NSString *_lastLiveRound;
    BOOL _wasInMatch;
    NSInteger _streak;                    // >0 chuỗi thắng, <0 chuỗi thua (Live tự đếm)
    NSArray<NSString *> *_liveShop;       // 5 tướng trong shop đọc từ màn hình
    NSArray<NSDictionary *> *_players;    // danh sách người chơi bên phải: @{name, hp}, trên → dưới (máu cao → thấp)
    NSMutableDictionary<NSString *, NSNumber *> *_nameSeen;   // đếm tên xuất hiện giữa màn hình (để biết tên của bạn)
    NSString *_ownName;
    NSMutableArray<NSString *> *_oppHistory;  // đối thủ đã gặp, theo thứ tự vòng
    NSString *_oppRound;                      // vòng đã ghi đối thủ
    NSArray<NSDictionary *> *_augOffer;       // thẻ lõi đang được đưa ra (đã xếp hạng)
    CFAbsoluteTime _augOfferAt;
    CFAbsoluteTime _lastHUDRefresh;
    NSArray<NSDictionary *> *_itemOffer;      // màn "Chọn Một" trang bị (đã xếp hạng)
    NSInteger _goldBeforeRound, _lastIncome;  // vàng cuối vòng trước / vàng thực nhận khi sang vòng
    NSString *_incomeRound, *_lastIncomeRound;
    BOOL _awaitIncome;
    CFAbsoluteTime _roundChangedAt;
    double _myScore;                          // sức mạnh sân bạn (tộc/hệ kích hoạt + cấp)
    NSMutableDictionary<NSString *, NSNumber *> *_oppScore;   // sức mạnh sân từng đối thủ (khi xem sân họ)
    NSString *_tlTarget, *_tlMode;            // mode: scout / fight / pve
    CFAbsoluteTime _tlAt;
    NSArray<NSDictionary *> *_bench;          // trang bị nhận ra ở hàng đồ: @{item, group}
    NSString *_benchCand; int _benchHits;
    NSUInteger _benchSeq;
    CFAbsoluteTime _itemOfferAt;
    NSInteger _shopMiss;
    NSInteger _xpCur, _xpNeed;
    NSString *_hudKey;
    NSDictionary *_hudCache;
    NSUInteger _urlIndex;       // nguồn tải model đang thử
    NSString *_lastDownloadError;
    UIButton *_importButton;
    UIButton *_sourceButton;
    BOOL _cloudBusy;
    NSString *_oppCountRound;
    NSMutableDictionary<NSString *, NSNumber *> *_oppCounts;
    UIButton *_ownNameButton;
    BOOL _autoAI;
    BOOL _autoAIRunning;
    UIButton *_autoAIButton;
    TFTGameStatePanel *_statePanel;
    UISegmentedControl *_aiSeg;
    UIStackView *_autoBox;
    UILabel *_autoInfo;
    UITextView *_autoAnswer;
    UILabel *_inputLabel;
    NSLayoutConstraint *_inputHeight;
    UIStackView *_manualResult;
    UIButton *_thinkButton;
    NSString *_autoFullAnswer;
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
        _fontSize = 17.0;   // cỡ chữ cố định, gọn gàng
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
        _autoAI = YES;   // chỉ còn chế độ tự động (đã bỏ nhập thủ công)
        NSDictionary *wl = [ud dictionaryForKey:@"gameWL"];
        _gameWins = [wl[@"w"] integerValue];
        _gameLosses = [wl[@"l"] integerValue];
        _lastResultRound = wl[@"r"];
        _placementSaved = [wl[@"p"] boolValue];
        _streak = [wl[@"s"] integerValue];
        if (![ud boolForKey:@"placementsResetV1"]) {   // xoá hạng ghi nhầm ở bản trước
            [ud removeObjectForKey:@"placements"];
            [ud setBool:YES forKey:@"placementsResetV1"];
        }
        _ownName = [ud stringForKey:@"ownName"];
        _nameSeen = [NSMutableDictionary dictionary];
        _oppHistory = [[ud arrayForKey:@"oppHistory"] mutableCopy] ?: [NSMutableArray array];
        atomic_store(&_stop, false);

        tft_predictor_init(&_predictor);
        NSString *statePath = [self predictorStatePath];
        if (statePath) tft_predictor_load(&_predictor, statePath.UTF8String);
    }
    return self;
}

- (void)dealloc {
    [_hookTimer invalidate];
    [_autoAITimer invalidate];
    [_metaTimer invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (const tft_comp_preset *)currentPreset {
    return _selectedComp ? [_selectedComp preset] : tft_comp_get(_compIndex);
}

#pragma mark Layout

- (UIButton *)smallButton:(NSString *)title icon:(NSString *)icon action:(SEL)sel {
    UIColor *accent = AccentForIcon(icon);
    UIButtonConfiguration *c = CardConfig(title, icon, accent);
    if (icon) c.image = TFTBadgeIcon(icon, accent, 24);
    c.imagePadding = 8;
    c.contentInsets = NSDirectionalEdgeInsetsMake(11, 10, 11, 10);
    c.imagePadding = 6;
    c.cornerStyle = UIButtonConfigurationCornerStyleMedium;
    UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:nil];
    objc_setAssociatedObject(b, kAccentKey, accent, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    TFTAddPressAnimation(b);
    if (sel) [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    [_scalable addObject:b];
    return b;
}

// Nút trong lưới: biểu tượng trên, chữ dưới 1 dòng — không bị dồn chữ dọc.
- (UIButton *)gridButton:(NSString *)title icon:(NSString *)icon action:(SEL)sel {
    UIColor *accent = AccentForIcon(icon);
    UIButtonConfiguration *c = CardConfig(title, icon, accent);
    if (icon) c.image = TFTBadgeIcon(icon, accent, 36);
    c.imagePlacement = NSDirectionalRectEdgeTop;
    c.imagePadding = 8;
    c.titleLineBreakMode = NSLineBreakByTruncatingTail;
    c.contentInsets = NSDirectionalEdgeInsetsMake(12, 4, 12, 4);
    UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:nil];
    objc_setAssociatedObject(b, kAccentKey, accent, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    TFTAddPressAnimation(b);
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    b.titleLabel.minimumScaleFactor = 0.6;
    if (sel) [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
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
    self.navigationItem.title = @"TFT Coach";
    self.view.backgroundColor = [UIColor colorWithRed:0.06 green:0.06 blue:0.09 alpha:1];

    UIFont *barFont = TFTRoundedFont(17, UIFontWeightBold);
    UIBarButtonItem *info = [[UIBarButtonItem alloc] initWithImage:TFTBadgeIcon(@"info", [UIColor colorWithRed:0.35 green:0.6 blue:1 alpha:1], 28) style:UIBarButtonItemStylePlain target:self action:@selector(showInfo)];
    UIBarButtonItem *lang = [[UIBarButtonItem alloc] initWithTitle:TFTL(@"EN", @"VI") style:UIBarButtonItemStylePlain target:self action:@selector(toggleLanguage)];
    [lang setTitleTextAttributes:@{NSFontAttributeName: barFont} forState:UIControlStateNormal];
    self.navigationItem.leftBarButtonItem = info;
    self.navigationItem.rightBarButtonItem = lang;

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

    // Tài khoản AI: đăng nhập bằng API key, chọn model (đặt đầu tab cho dễ thấy)
    _sourceButton = [self smallButton:TFTL(@"AI", @"AI") icon:@"person.crop.circle.badge.checkmark" action:@selector(openAISource)];
    _sourceButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    [_stack addArrangedSubview:_sourceButton];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(aiSourceChanged) name:TFTAISourceChangedNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(localModelChanged) name:TFTLocalModelChangedNotification object:nil];

    // Status + download
    _statusLabel = [self sectionLabel:TFTL(@"Đang nạp model…", @"Loading model…")];
    _statusLabel.textColor = UIColor.secondaryLabelColor;
    [_stack addArrangedSubview:_statusLabel];
    [self updateSourceButton];

    _progress = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    _progress.hidden = YES;
    [_stack addArrangedSubview:_progress];

    _downloadButton = [self smallButton:TFTL(@"Tải model (610 MB)", @"Download model (610 MB)") icon:@"arrow.down" action:@selector(downloadModel)];
    _downloadButton.hidden = YES;
    _importButton = [self smallButton:TFTL(@"Chọn file model (.gguf)", @"Pick model file (.gguf)") icon:@"square.and.arrow.down.fill" action:@selector(importModel)];
    [_stack addArrangedSubview:[self rowOf:@[_downloadButton, _importButton]]];

    // Live HUD card (rank/LP, Model #N, econ save/roll alert, Qwen summary, round win %, lobby pace)
    _hudPreview = [TFTLiveHUDView new];
    UITapGestureRecognizer *hudTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openCoach)];
    [_hudPreview addGestureRecognizer:hudTap];
    [_stack addArrangedSubview:_hudPreview];

    _econBanner = [self textBox:NO];
    [_scalable removeObject:_econBanner];
    _econBanner.textContainerInset = UIEdgeInsetsMake(10, 8, 10, 8);
    [_stack addArrangedSubview:_econBanner];

    _pip = [[TFTPiPOverlayController alloc] initWithHostView:self.view hudView:_hudPreview];
    __weak typeof(self) weakPiP = self;
    _pip.onError = ^(NSString *msg) { [weakPiP flashStatus:msg]; };
    _pip.onStateChange = ^(BOOL active) { [weakPiP updatePiPButton:active]; };
    _pip.onSkip = ^(NSInteger dir) { [weakPiP stepLevel:dir]; };
    _pip.onRestore = ^{ dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [weakPiP openCoach]; }); };
    _hudPreview.onImagesLoaded = ^{ [weakPiP.pipRef refreshFrame]; };

    // Ván của bạn: nhập nhanh vòng, cấp, vàng, máu, tướng (iOS không cho app đọc dữ liệu từ game khác)
    [_stack addArrangedSubview:[self sectionLabel:TFTL(@"Ván của bạn", @"Your game")]];
    [_stack addArrangedSubview:[TFTLiveReaderView new]];
    _ownNameButton = [self smallButton:@"" icon:@"person.crop.circle.fill" action:nil];
    _ownNameButton.showsMenuAsPrimaryAction = YES;
    __weak typeof(self) weakName = self;
    _ownNameButton.menu = [UIMenu menuWithChildren:@[[UIDeferredMenuElement elementWithUncachedProvider:^(void (^completion)(NSArray<UIMenuElement *> *)) {
        completion([weakName ownNameMenuItems]);
    }]]];
    [_stack addArrangedSubview:_ownNameButton];
    [self updateOwnNameButton];
    _statePanel = [TFTGameStatePanel new];
    __weak typeof(self) weakPanel = self;
    _statePanel.onChange = ^{ [weakPanel quickStateChanged]; };
    [_stack addArrangedSubview:_statePanel];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(screenStateArrived:) name:TFTScreenStateNotification object:nil];

    _pipButton = [self gridButton:TFTL(@"HUD nổi", @"Floating HUD") icon:@"rectangle.on.rectangle" action:@selector(togglePiP)];
    _alertButton = [self gridButton:(_alertsEnabled ? TFTL(@"Báo: Bật", @"Alerts: On") : TFTL(@"Báo: Tắt", @"Alerts: Off"))
                               icon:(_alertsEnabled ? @"bell.fill" : @"bell.slash.fill")
                             action:@selector(toggleAlerts)];
    [_stack addArrangedSubview:[self rowOf:@[_pipButton, _alertButton]]];
    [_stack addArrangedSubview:[self rowOf:@[
        [self gridButton:TFTL(@"Thắng", @"Won") icon:@"checkmark" action:@selector(recordRoundWon)],
        [self gridButton:TFTL(@"Thua", @"Lost") icon:@"xmark" action:@selector(recordRoundLost)],
        [self gridButton:TFTL(@"Ghi trận", @"Log game") icon:@"chart.bar.fill" action:@selector(recordMatchTapped)],
    ]]];

    // Đội hình đang theo (ảnh tướng + trang bị, tự cập nhật từ lolchess.gg & MetaTFT)
    [_stack setCustomSpacing:18 afterView:_stack.arrangedSubviews.lastObject];
    UILabel *compTitle = [self sectionLabel:TFTL(@"Đội hình đang theo", @"Comp you're following")];
    [_stack addArrangedSubview:compTitle];
    _compCard = [TFTCompCardView new];
    _compCard.compact = YES;
    UITapGestureRecognizer *tapCard = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openCoach)];
    [_compCard addGestureRecognizer:tapCard];
    [_stack addArrangedSubview:_compCard];

    _compButton = [self gridButton:TFTL(@"Đổi đội hình", @"Change comp") icon:@"square.grid.2x2.fill" action:@selector(openCompPicker)];
    _metaRefreshButton = [self gridButton:TFTL(@"Cập nhật meta", @"Update meta") icon:@"arrow.clockwise" action:@selector(refreshMetaTapped)];
    [_stack addArrangedSubview:[self rowOf:@[_compButton, _metaRefreshButton]]];
    _metaInfoLabel = [self sectionLabel:@""];
    _metaInfoLabel.textColor = UIColor.secondaryLabelColor;
    [_stack addArrangedSubview:_metaInfoLabel];
    [_stack setCustomSpacing:18 afterView:_metaInfoLabel];

    // ===== Hỏi AI: 2 chế độ Tự động / Nhập thủ công =====
    UILabel *aiTitle = [self sectionLabel:TFTL(@"Hỏi AI", @"Ask AI")];
    aiTitle.hidden = YES;   // AI chạy tự động hoàn toàn, kết quả hiện trên HUD
    [_stack addArrangedSubview:aiTitle];
    _aiSeg = [[UISegmentedControl alloc] initWithItems:@[TFTL(@"Tự động", @"Automatic"), TFTL(@"Nhập thủ công", @"Manual")]];
    _aiSeg.selectedSegmentIndex = _autoAI ? 0 : 1;
    [_aiSeg.heightAnchor constraintEqualToConstant:44].active = YES;
    [_aiSeg addTarget:self action:@selector(aiModeChanged) forControlEvents:UIControlEventValueChanged];
    [_stack addArrangedSubview:_aiSeg];
    _aiSeg.hidden = YES;

    // Tự động: AI tự hỏi theo đội + cấp + ván, hiện câu trả lời mới nhất.
    _autoBox = [UIStackView new];
    _autoBox.axis = UILayoutConstraintAxisVertical;
    _autoBox.spacing = 10;
    _autoInfo = [self sectionLabel:@""];
    _autoInfo.textColor = UIColor.secondaryLabelColor;
    [_autoBox addArrangedSubview:_autoInfo];
    _autoAnswer = [self textBox:NO];
    _autoAnswer.textColor = [UIColor colorWithRed:0.62 green:0.86 blue:1.0 alpha:1];
    [_autoBox addArrangedSubview:_autoAnswer];
    [_autoBox addArrangedSubview:[self rowOf:@[
        [self smallButton:TFTL(@"Hỏi lại ngay", @"Ask now") icon:@"sparkle" action:@selector(askAutoNow)],
        [self smallButton:TFTL(@"Chép", @"Copy") icon:@"doc.on.doc.fill" action:@selector(copyAutoAnswer)],
    ]]];
    [_stack addArrangedSubview:_autoBox];

    // Nhập thủ công: chọn chế độ, sửa ván, bấm hỏi.
    UIButtonConfiguration *mc = [UIButtonConfiguration grayButtonConfiguration];
    mc.imagePadding = 8;
    mc.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    _modeButton = [UIButton buttonWithConfiguration:mc primaryAction:nil];
    _modeButton.showsMenuAsPrimaryAction = YES;
    _modeButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    [_scalable addObject:_modeButton];
    [_stack addArrangedSubview:_modeButton];

    _inputLabel = [self sectionLabel:@""];
    _inputLabel.textColor = UIColor.secondaryLabelColor;
    [_stack addArrangedSubview:_inputLabel];
    _input = [self textBox:YES];
    _input.delegate = self;
    _inputHeight = [_input.heightAnchor constraintEqualToConstant:200];
    _inputHeight.active = YES;
    UIToolbar *bar = [[UIToolbar alloc] initWithFrame:CGRectMake(0, 0, 320, 44)];
    UIBarButtonItem *done = [[UIBarButtonItem alloc] initWithTitle:TFTL(@"Xong", @"Done") style:UIBarButtonItemStyleDone target:self action:@selector(hideKeyboard)];
    [done setTitleTextAttributes:@{NSFontAttributeName: TFTRoundedFont(20, UIFontWeightSemibold)} forState:UIControlStateNormal];
    bar.items = @[[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil], done];
    [bar sizeToFit];
    _input.inputAccessoryView = bar;
    [_stack addArrangedSubview:_input];
    UIStackView *inputTools = [self rowOf:@[
        [self smallButton:TFTL(@"Mẫu", @"Template") icon:@"doc.text.fill" action:@selector(resetTemplate)],
        [self smallButton:TFTL(@"Dán", @"Paste") icon:@"doc.on.clipboard.fill" action:@selector(pasteInput)],
        [self smallButton:TFTL(@"Xoá", @"Clear") icon:@"trash.fill" action:@selector(clearInput)],
    ]];
    [_stack addArrangedSubview:inputTools];
    // Đã bỏ nhập thủ công: ô ván chỉ còn là dữ liệu ẩn, do Live và bảng "Ván của bạn" tự điền.
    _inputLabel.hidden = YES;
    _input.hidden = YES;
    inputTools.hidden = YES;

    UIButtonConfiguration *ac = [UIButtonConfiguration filledButtonConfiguration];
    ac.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    ac.imagePadding = 10;
    ac.contentInsets = NSDirectionalEdgeInsetsMake(16, 16, 16, 16);
    _askButton = [UIButton buttonWithConfiguration:ac primaryAction:nil];
    [_askButton addTarget:self action:@selector(askTapped) forControlEvents:UIControlEventTouchUpInside];
    [_scalable addObject:_askButton];
    [_stack addArrangedSubview:_askButton];

    _manualResult = [UIStackView new];
    _manualResult.axis = UILayoutConstraintAxisVertical;
    _manualResult.spacing = 10;
    _resultTitle = [self sectionLabel:TFTL(@"Kết quả", @"Result")];
    [_manualResult addArrangedSubview:_resultTitle];
    _answer = [self textBox:NO];
    _answer.text = TFTL(@"Bấm “HỎI MODEL” để nhận gợi ý.", @"Tap “ASK MODEL” for advice.");
    [_manualResult addArrangedSubview:_answer];
    _thinkButton = [self smallButton:TFTL(@"Xem AI suy nghĩ", @"Show reasoning") icon:@"brain" action:@selector(toggleThink)];
    [_manualResult addArrangedSubview:[self rowOf:@[
        [self smallButton:TFTL(@"Chép", @"Copy") icon:@"doc.on.doc.fill" action:@selector(copyAnswer)],
        [self smallButton:@"JSON" icon:@"curlybraces" action:@selector(copyRaw)],
        _thinkButton,
    ]]];
    _thinkTitle = [self sectionLabel:TFTL(@"Model suy nghĩ:", @"Model reasoning:")];
    _thinkTitle.textColor = UIColor.secondaryLabelColor;
    _thinkTitle.hidden = YES;
    [_manualResult addArrangedSubview:_thinkTitle];
    _think = [self textBox:NO];
    _think.textColor = UIColor.secondaryLabelColor;
    _think.hidden = YES;
    [_manualResult addArrangedSubview:_think];
    [_stack addArrangedSubview:_manualResult];

    _speedLabel = [self sectionLabel:@""];
    _speedLabel.textColor = UIColor.tertiaryLabelColor;
    [_stack addArrangedSubview:_speedLabel];
    UILabel *brand = [UILabel new];
    brand.text = TFTBrandOK() ? TFTBrand() : TFTL(@"Bản bị sửa đổi", @"Modified build");
    brand.font = TFTRoundedFont(13, UIFontWeightSemibold);
    brand.textColor = [UIColor colorWithWhite:1 alpha:0.35];
    brand.textAlignment = NSTextAlignmentCenter;
    [_stack addArrangedSubview:brand];

    [self showSelectedComp];
    [self applyAIMode];
    [self rebuildModeMenu];
    if (_mode != TFTModePlan) { _mode = TFTModePlan; [self rebuildModeMenu]; }
    [self loadInputForMode];
    _input.text = [_statePanel stateTextWithComp:_selectedComp];   // ván lấy từ bảng/Live, không nhập tay
    [TFTMetaStore.shared ensureLookup:^{ [TFTItemVision.shared prepare]; }];   // tải icon trang bị để nhận diện bằng hình
    [self applyFonts];
    [self updateAskButton];
    [self refreshHUDFromState];

    if (_alertsEnabled) [self requestNotificationPermission];

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(appBackground) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(appActive) name:UIApplicationDidBecomeActiveNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(metaUpdated) name:TFTMetaStoreDidUpdateNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(appForeground) name:UIApplicationWillEnterForegroundNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(followComp:) name:TFTFollowCompNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(levelPicked:) name:TFTLevelChangedNotification object:nil];
    __weak typeof(self) weakAI = self;
    TFTGlobalAskAI = ^(NSString *prompt, void (^update)(NSString *, BOOL)) { [weakAI runLevelAI:prompt update:update]; };
    [self loadGuide];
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

- (void)appForeground { [TFTMetaStore.shared refreshIfStale]; [self scheduleAutoAI]; }

- (void)showSelectedComp {
    if (_selectedComp) {
        [_compCard showComp:_selectedComp];
    } else {
        const tft_comp_preset *p = tft_comp_get(_compIndex);
        if (_compIndex == 0) {
            [_compCard showPlaceholder:TFTL(@"Tự theo bài trong khung nhập — chạm để chọn đội meta", @"Following the text box — tap to pick a meta comp")];
        } else {
            [_compCard showPlaceholder:[NSString stringWithFormat:TFTL(@"%@ (%@) — chạm để chọn đội meta có ảnh", @"%@ (%@) — tap to pick a meta comp with images"), U(p->name), U(p->style_label)]];
        }
    }
    [self updateMetaInfo];
}

- (void)updateMetaInfo {
    TFTMetaStore *st = TFTMetaStore.shared;
    NSString *info;
    if (st.isRefreshing) {
        info = TFTL(@"Đang tải meta mới nhất từ lolchess.gg và MetaTFT…", @"Loading the latest meta from lolchess.gg and MetaTFT…");
    } else {
        info = [NSString stringWithFormat:TFTL(@"Meta %@ · %lu đội%@%@", @"Meta %@ · %lu comps%@%@"), [st updatedAgoText], (unsigned long)st.comps.count,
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
            [self loadGuide];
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
    [[self topController] presentViewController:nav animated:YES completion:nil];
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
    _hudLevel = 0;
    _hudAIText = nil;
    [self showSelectedComp];
    [self loadGuide];
}

- (void)rebuildModeMenu {
    NSMutableArray *actions = [NSMutableArray array];
    __weak typeof(self) weakSelf = self;
    for (NSInteger i = 0; i < TFTModeCount; i++) {
        UIAction *a = [UIAction actionWithTitle:ModeTitle((TFTMode)i) image:TFTBadgeIcon(ModeIcon((TFTMode)i), UIColor.systemIndigoColor, 24) identifier:nil handler:^(__kindof UIAction *action) {
            [weakSelf switchToMode:(TFTMode)i];
        }];
        a.state = (i == _mode) ? UIMenuElementStateOn : UIMenuElementStateOff;
        [actions addObject:a];
    }
    _modeButton.menu = [UIMenu menuWithTitle:TFTL(@"Chọn chế độ", @"Choose mode") children:actions];
    UIButtonConfiguration *c = _modeButton.configuration;
    c.title = [NSString stringWithFormat:TFTL(@"Chế độ: %@  ▾", @"Mode: %@  ▾"), ModeTitle(_mode)];
    c.image = TFTBadgeIcon(ModeIcon(_mode), UIColor.systemIndigoColor, 26);
    objc_setAssociatedObject(_modeButton, kAccentKey, [UIColor colorWithRed:0.55 green:0.75 blue:1.0 alpha:1], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    _modeButton.configuration = c;
    [self applyFontToButton:_modeButton bold:YES];
}

#pragma mark Fonts

- (UIFont *)font:(CGFloat)size bold:(BOOL)bold {
    return TFTRoundedFont(size, bold ? UIFontWeightBold : UIFontWeightRegular);
}

- (void)applyFontToButton:(UIButton *)b bold:(BOOL)bold {
    UIButtonConfiguration *c = b.configuration;
    if (!c) return;
    CGFloat size = (b == _askButton) ? _fontSize + 3 : _fontSize - 1;
    if ([_gridButtons containsObject:b]) size = MIN(_fontSize - 3, 17);
    else if (b != _askButton && b != _modeButton) size = MIN(_fontSize - 3, 16);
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
            if (t == _answer) t.font = TFTRoundedFont(_fontSize + 1, UIFontWeightMedium);
            else if (t == _think) t.font = [self font:_fontSize - 3 bold:NO];
            else t.font = [self font:_fontSize bold:NO];
        }
    }
}

- (void)toggleLanguage { TFTSetEnglish(!TFTIsEnglish()); }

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
- (void)copyAnswer { UIPasteboard.generalPasteboard.string = _answer.text ?: @""; [self flashStatus:TFTL(@"Đã chép kết quả.", @"Result copied.")]; }
- (void)copyRaw { UIPasteboard.generalPasteboard.string = [_raw copy]; [self flashStatus:TFTL(@"Đã chép bản gốc của model.", @"Raw model output copied.")]; }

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
        toast.backgroundColor = [UIColor colorWithRed:0.14 green:0.13 blue:0.24 alpha:0.96];
        toast.layer.borderWidth = 1;
        toast.layer.borderColor = [UIColor colorWithRed:0.58 green:0.45 blue:1 alpha:0.6].CGColor;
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
    toast.font = TFTRoundedFont(MAX(15, _fontSize - 3), UIFontWeightSemibold);
    NSMutableAttributedString *ta = [TFTRichText([NSString stringWithFormat:@"\n%@\n", s], toast.font, UIColor.whiteColor) mutableCopy];
    toast.attributedText = ta;
    [self.view bringSubviewToFront:toast];
    toast.alpha = 0;
    toast.transform = CGAffineTransformMakeTranslation(0, -30);
    [UIView animateWithDuration:0.5 delay:0 usingSpringWithDamping:0.7 initialSpringVelocity:0.6 options:0 animations:^{
        toast.alpha = 1;
        toast.transform = CGAffineTransformIdentity;
    } completion:nil];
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
    NSURL *docs = [self documentsDir];
    // Model người dùng tự chọn (model cá nhân .gguf) được ưu tiên.
    NSString *sel = [NSUserDefaults.standardUserDefaults stringForKey:@"localModelFile"];
    if (sel.length) {
        NSString *p = [docs.path stringByAppendingPathComponent:sel];
        if ([NSFileManager.defaultManager fileExistsAtPath:p]) return p;
    }
    NSString *bundled = [NSBundle.mainBundle pathForResource:@"tft-qwen3-0.6b-q8_0" ofType:@"gguf"];
    if (bundled) return bundled;
    NSString *preferred = [docs URLByAppendingPathComponent:kModelFileName].path;
    if ([NSFileManager.defaultManager fileExistsAtPath:preferred]) return preferred;
    NSArray *files = [NSFileManager.defaultManager contentsOfDirectoryAtPath:docs.path error:nil];
    for (NSString *f in files) {
        if ([f.pathExtension.lowercaseString isEqualToString:@"gguf"]) return [docs.path stringByAppendingPathComponent:f];
    }
    return nil;
}

// Đổi model trong máy (người dùng chọn / thêm model cá nhân): nạp lại.
- (void)localModelChanged {
    dispatch_async(_queue, ^{
        if (gEngineCPU) { tft_engine_free(gEngineCPU); gEngineCPU = NULL; }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self->_busy) return;
            if (gEngine) { tft_engine_free(gEngine); gEngine = NULL; }
            self->_engine = NULL;
            if ([TFTCloudAI provider] == TFTAIProviderLocal) [self startLoadingModel];
        });
    });
}

- (void)startLoadingModel {
    if ([TFTCloudAI active] && !gEngine) {   // dùng AI đám mây: không nạp model 610 MB cho nhẹ máy
        _statusLabel.text = [NSString stringWithFormat:TFTL(@"Đang dùng AI đám mây: %@", @"Using cloud AI: %@"), [TFTCloudAI summary]];
        _downloadButton.hidden = YES;
        [self updateAskButton];
        return;
    }
    if (gEngine) {
        _engine = gEngine;
        _usingGPU = gUsingGPU;
        _statusLabel.text = gUsingGPU ? TFTL(@"Model sẵn sàng (chạy bằng GPU).", @"Model ready (GPU).") : TFTL(@"Model sẵn sàng (chạy bằng CPU).", @"Model ready (CPU).");
        _downloadButton.hidden = YES;
        [self updateAskButton];
        return;
    }
    NSString *path = [self findModelPath];
    if (!path) {
        _statusLabel.text = TFTL(@"Chưa có model trong máy. Bấm nút bên dưới để tải (610 MB, chỉ tải 1 lần), hoặc chép file .gguf vào app Tệp › Trên iPhone › TFT Coach rồi mở lại app.", @"No model on this phone yet. Tap below to download (610 MB, once), or copy the .gguf file to Files › On My iPhone › TFT Coach and reopen the app.");
        _downloadButton.hidden = NO;
        [self updateAskButton];
        return;
    }
    _downloadButton.hidden = YES;
    _statusLabel.text = TFTL(@"Đang nạp model… (vài giây)", @"Loading model… (a few seconds)");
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
            gEngine = e;
            gUsingGPU = gpu;
            dispatch_async(dispatch_get_main_queue(), ^{ [self scheduleAutoAI]; });
            if (e) {
                self->_statusLabel.text = gpu ? TFTL(@"Model sẵn sàng (chạy bằng GPU).", @"Model ready (GPU).") : TFTL(@"Model sẵn sàng (chạy bằng CPU).", @"Model ready (CPU).");
            } else {
                self->_statusLabel.text = [NSString stringWithFormat:TFTL(@"Lỗi nạp model: %@", @"Model load error: %@"), msg];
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
    _statusLabel.text = TFTL(@"Đang tải model… Giữ app mở, không khoá màn hình.", @"Downloading model… Keep the app open, don't lock the screen.");
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
    cfg.timeoutIntervalForResource = 60 * 60;
    _session = [NSURLSession sessionWithConfiguration:cfg delegate:self delegateQueue:NSOperationQueue.mainQueue];
    _urlIndex = 0;
    _lastDownloadError = nil;
    [UIApplication sharedApplication].idleTimerDisabled = YES;
    // Hỏi GitHub file .gguf nào đang có trong Release "model" (tên file nào cũng được).
    NSURL *api = [NSURL URLWithString:@"https://api.github.com/repos/iOSVNNews/TFTCoach/releases/tags/model"];
    [[NSURLSession.sharedSession dataTaskWithURL:api completionHandler:^(NSData *data, NSURLResponse *resp, NSError *error) {
        NSMutableArray *urls = [NSMutableArray array];
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if ([json isKindOfClass:NSDictionary.class])
            for (NSDictionary *a in json[@"assets"])
                if ([a isKindOfClass:NSDictionary.class] && [[a[@"name"] lowercaseString] hasSuffix:@".gguf"] && a[@"browser_download_url"])
                    [urls addObject:a[@"browser_download_url"]];
        gModelURLs = nil;
        for (NSString *u in ModelURLs()) if (![urls containsObject:u]) [urls addObject:u];
        gModelURLs = urls;
        dispatch_async(dispatch_get_main_queue(), ^{
            [[self->_session downloadTaskWithURL:[NSURL URLWithString:ModelURLs()[0]]] resume];
        });
    }] resume];
}

// Thêm model thủ công: chọn file .gguf trong app Tệp (iCloud, Trên iPhone, Google Drive…).
- (void)importModel {
    UTType *gguf = [UTType typeWithFilenameExtension:@"gguf"];
    NSArray *types = gguf ? @[gguf, UTTypeData] : @[UTTypeData];
    UIDocumentPickerViewController *dp = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:YES];
    dp.delegate = self;
    dp.allowsMultipleSelection = NO;
    [[self topController] presentViewController:dp animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *src = urls.firstObject;
    if (!src) return;
    if (![src.pathExtension.lowercaseString isEqualToString:@"gguf"]) {
        [self flashStatus:TFTL(@"Hãy chọn file có đuôi .gguf", @"Please pick a .gguf file")];
        return;
    }
    _statusLabel.text = TFTL(@"Đang chép model vào app…", @"Copying model into the app…");
    NSString *fname = [[src.lastPathComponent componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/:\\"]] componentsJoinedByString:@"_"];
    NSURL *dest = [[self documentsDir] URLByAppendingPathComponent:fname.length ? fname : kModelFileName];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL access = [src startAccessingSecurityScopedResource];
        NSError *err = nil;
        [NSFileManager.defaultManager removeItemAtURL:dest error:nil];
        BOOL ok = [NSFileManager.defaultManager moveItemAtURL:src toURL:dest error:&err] ||
                  [NSFileManager.defaultManager copyItemAtURL:src toURL:dest error:&err];
        if (access) [src stopAccessingSecurityScopedResource];
        long long size = [[NSFileManager.defaultManager attributesOfItemAtPath:dest.path error:nil] fileSize];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!ok || size < 20 * 1024 * 1024) {
                [NSFileManager.defaultManager removeItemAtURL:dest error:nil];
                self->_statusLabel.text = ok ? TFTL(@"File quá nhỏ, không phải model đầy đủ.", @"File is too small to be the full model.")
                                             : [NSString stringWithFormat:TFTL(@"Không chép được: %@", @"Copy failed: %@"), err.localizedDescription];
                return;
            }
            [NSUserDefaults.standardUserDefaults setObject:dest.lastPathComponent forKey:@"localModelFile"];
            [TFTCloudAI setProvider:TFTAIProviderLocal];
            [self localModelChanged];
        });
    });
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)downloadTask didWriteData:(int64_t)bytesWritten totalBytesWritten:(int64_t)total totalBytesExpectedToWrite:(int64_t)expected {
    if (expected <= 0) expected = kModelBytes;
    _progress.progress = (float)total / (float)expected;
    _statusLabel.text = [NSString stringWithFormat:TFTL(@"Đang tải model… %.0f / %.0f MB", @"Downloading model… %.0f / %.0f MB"), total / 1048576.0, expected / 1048576.0];
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)downloadTask didFinishDownloadingToURL:(NSURL *)location {
    NSHTTPURLResponse *resp = (NSHTTPURLResponse *)downloadTask.response;
    NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:location.path error:nil];
    long long size = [attrs fileSize];
    if (resp.statusCode != 200 || size < 100 * 1024 * 1024) {
        _lastDownloadError = [NSString stringWithFormat:@"%ld", (long)resp.statusCode];
        return;   // didCompleteWithError sẽ thử nguồn kế tiếp
    }
    _lastDownloadError = nil;
    NSURL *dest = [[self documentsDir] URLByAppendingPathComponent:kModelFileName];
    [NSFileManager.defaultManager removeItemAtURL:dest error:nil];
    NSError *err = nil;
    if (![NSFileManager.defaultManager moveItemAtURL:location toURL:dest error:&err]) {
        _statusLabel.text = [NSString stringWithFormat:TFTL(@"Không lưu được model: %@", @"Could not save model: %@"), err.localizedDescription];
    }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    // Nguồn này lỗi (404, mất mạng…) → thử nguồn kế tiếp.
    if ((error || _lastDownloadError) && _urlIndex + 1 < ModelURLs().count && ![self findModelPath]) {
        _urlIndex++;
        _lastDownloadError = nil;
        _progress.progress = 0;
        _statusLabel.text = [NSString stringWithFormat:TFTL(@"Nguồn %lu lỗi, đang thử nguồn %lu…", @"Source %lu failed, trying source %lu…"), (unsigned long)_urlIndex, (unsigned long)_urlIndex + 1];
        [[_session downloadTaskWithURL:[NSURL URLWithString:ModelURLs()[_urlIndex]]] resume];
        return;
    }
    [UIApplication sharedApplication].idleTimerDisabled = NO;
    [_session finishTasksAndInvalidate];
    _session = nil;
    _progress.hidden = YES;
    _downloadButton.enabled = YES;
    if (![self findModelPath]) {
        _statusLabel.text = [NSString stringWithFormat:TFTL(@"Không tải được model (%@). Bấm \"Chọn file model\" để thêm file .gguf từ app Tệp.", @"Could not download the model (%@). Tap \"Pick model file\" to add a .gguf from Files."),
                             error ? error.localizedDescription : (_lastDownloadError ? [@"mã " stringByAppendingString:_lastDownloadError] : @"?")];
        return;
    }
    [self startLoadingModel];
}

#pragma mark Own name

- (void)updateOwnNameButton {
    UIButtonConfiguration *c = _ownNameButton.configuration;
    c.title = _ownName.length ? [NSString stringWithFormat:TFTL(@"Tên bạn trong game: %@", @"Your in-game name: %@"), _ownName]
                              : TFTL(@"Tên bạn trong game: chạm để chọn", @"Your in-game name: tap to pick");
    _ownNameButton.configuration = c;
    [self applyFontToButton:_ownNameButton bold:NO];
}

- (NSArray<UIMenuElement *> *)ownNameMenuItems {
    NSMutableArray *items = [NSMutableArray array];
    __weak typeof(self) weakSelf = self;
    for (NSDictionary *p in _players) {
        NSString *n = p[@"name"];
        UIAction *a = [UIAction actionWithTitle:n image:nil identifier:nil handler:^(UIAction *x) {
            typeof(self) me = weakSelf;
            if (!me) return;
            me->_ownName = n;
            [NSUserDefaults.standardUserDefaults setObject:n forKey:@"ownName"];
            [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"ownNameManual"];
            [me updateOwnNameButton];
            [me refreshHUDFromState];
        }];
        if (_ownName && [self name:n matches:_ownName]) a.state = UIMenuElementStateOn;
        [items addObject:a];
    }
    if (!items.count) [items addObject:[UIAction actionWithTitle:TFTL(@"Bật Live và vào trận để thấy danh sách người chơi", @"Start Live and join a game to see players") image:nil identifier:nil handler:^(UIAction *x) {}]];
    [items addObject:[UIAction actionWithTitle:TFTL(@"Tự nhận diện", @"Detect automatically") image:TFTBadgeIcon(@"wand.and.stars", UIColor.systemPurpleColor, 24) identifier:nil handler:^(UIAction *x) {
        [NSUserDefaults.standardUserDefaults setBool:NO forKey:@"ownNameManual"];
    }]];
    return items;
}

#pragma mark AI source

- (BOOL)aiReady { return [TFTCloudAI active] || _engine != NULL; }

- (void)updateSourceButton {
    UIButtonConfiguration *c = _sourceButton.configuration;
    c.title = [NSString stringWithFormat:TFTL(@"AI: %@", @"AI: %@"), [TFTCloudAI summary]];
    c.subtitle = TFTL(@"Đăng nhập API key · chọn model ›", @"Sign in with API key · pick model ›");
    c.titleLineBreakMode = NSLineBreakByTruncatingTail;
    _sourceButton.configuration = c;
    [self applyFontToButton:_sourceButton bold:YES];
}

- (void)openAISource {
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[TFTAISourceViewController new]];
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)aiSourceChanged {
    [self updateSourceButton];
    [TFTMetaStore.shared translateTipsIfNeeded];
    _lastAIKey = nil;
    if ([TFTCloudAI active]) _statusLabel.text = [NSString stringWithFormat:TFTL(@"Đang dùng AI đám mây: %@", @"Using cloud AI: %@"), [TFTCloudAI summary]];
    else if ([TFTCloudAI provider] == TFTAIProviderLocal && !_engine && !_busy) [self startLoadingModel];
    [self scheduleAutoAI];
}

#pragma mark Generation

- (void)updateAskButton {
    UIButtonConfiguration *c = _askButton.configuration;
    if (_busy && _engine) {
        c.title = TFTL(@"DỪNG", @"STOP");
        c.image = TFTBadgeIcon(@"stop.fill", UIColor.systemRedColor, 26);
        c.baseBackgroundColor = UIColor.systemRedColor;
    } else {
        c.title = TFTL(@"HỎI MODEL", @"ASK MODEL");
        c.image = TFTBadgeIcon(@"sparkle", UIColor.systemPurpleColor, 26);
        c.baseBackgroundColor = [UIColor colorWithRed:0.42 green:0.30 blue:0.95 alpha:1];
    }
    _askButton.configuration = c;
    _askButton.enabled = (_engine != NULL);
    [self applyFontToButton:_askButton bold:YES];
}

- (void)appBackground {
    atomic_store(&_stop, true);
    if (_currentJob.gpu) _currentJob.cancelled = YES;   // GPU không chạy được ở nền
}

- (void)appActive {
    // Quay lại app: dùng lại GPU, giải phóng bản CPU cho nhẹ máy.
    dispatch_async(_queue, ^{
        if (gEngineCPU) { tft_engine_free(gEngineCPU); gEngineCPU = NULL; }
    });
}

- (void)askTapped {
    if (!_engine) return;
    if (_busy) { atomic_store(&_stop, true); return; }
    NSString *question = [_input.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (question.length == 0) { [self flashStatus:TFTL(@"Hãy nhập nội dung trước.", @"Enter something first.")]; return; }
    [self hideKeyboard];
    [self saveInput];

    _busy = YES;
    atomic_store(&_stop, false);
    [_raw setString:@""];
    _answer.text = TFTL(@"Đang nghĩ…", @"Thinking…");
    _think.text = @"";
    _speedLabel.text = @"";
    [self updateAskButton];

    NSString *sys = (_mode == TFTModeKnowledge) ? (TFTIsEnglish() ? kSystemKnowledgeEN : kSystemKnowledge) : kSystemDecision;
    NSString *promptToSend = question;
    if (_mode == TFTModePlan || _mode == TFTModeEconomy || _mode == TFTModeAugment) {
        char injected[8192];
        tft_comp_inject_into_prompt([self currentPreset], question.UTF8String, injected, sizeof(injected));
        if (injected[0]) promptToSend = U(injected);
        NSString *boardLine = [self levelBoardLine];
        if (boardLine.length) promptToSend = [promptToSend stringByAppendingFormat:@"\n%@", boardLine];
        NSArray *adv = TFTMetaAdvice(_selectedComp, _guide, [self effectiveLevel], question);
        NSMutableArray *advKeep = [NSMutableArray array];
        for (NSString *a in adv) if (![a hasPrefix:@"ℹ️"]) [advKeep addObject:a];
        if (advKeep.count) promptToSend = [promptToSend stringByAppendingFormat:@"\nGợi ý theo meta đã chọn: %@. Chỉ mua và ra sân tướng thuộc đội meta.", [advKeep componentsJoinedByString:@"; "]];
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
    _answer.text = a.length ? a : TFTL(@"Đang nghĩ…", @"Thinking…");
}

- (void)finishWithTokens:(int)n speed:(double)tps error:(NSString *)err knowledge:(BOOL)knowledge {
    _busy = NO;
    [self updateAskButton];
    if (n < 0) {
        _answer.text = [NSString stringWithFormat:TFTL(@"Lỗi: %@", @"Error: %@"), err];
        return;
    }
    NSString *t, *a;
    [self splitRaw:_raw think:&t answer:&a];
    _think.text = t.length ? t : TFTL(@"(không có)", @"(none)");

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
    _hudAIText = [self shortAI:compactDecision];
    [self refreshHUDFromState];
    NSArray *metaAdv = TFTMetaAdvice(_selectedComp, _guide, [self effectiveLevel], _input.text ?: @"");
    if (_selectedComp && metaAdv.count && !knowledge) {
        a = [NSString stringWithFormat:@"%@\n\n%@ %@:\n%@", a ?: @"", TFTL(@"Theo meta đã chọn", @"Following meta"), _selectedComp.name,
             [metaAdv componentsJoinedByString:@"\n"]];
    }
    _answer.text = a.length ? a : TFTL(@"(Model không trả lời — thử lại hoặc rút gọn nội dung.)", @"(No answer — try again or shorten the input.)");
    BOOL stopped = atomic_load(&_stop);
    _speedLabel.text = [NSString stringWithFormat:TFTL(@"%@%d token · %.1f token/giây · %@", @"%@%d tokens · %.1f tokens/s · %@"), stopped ? TFTL(@"Đã dừng · ", @"Stopped · ") : @"", n, tps, _usingGPU ? @"GPU" : @"CPU"];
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
    c.title = _alertsEnabled ? TFTL(@"Báo: Bật", @"Alerts: On") : TFTL(@"Báo: Tắt", @"Alerts: Off");
    NSString *bellIcon = _alertsEnabled ? @"bell.fill" : @"bell.slash.fill";
    c.image = TFTBadgeIcon(bellIcon, AccentForIcon(bellIcon), 36);
    _alertButton.configuration = c;
    [self applyFontToButton:_alertButton bold:NO];
    if (_alertsEnabled) {
        [self requestNotificationPermission];
        [self flashStatus:TFTL(@"Đã bật thông báo real-time giữ vàng / roll.", @"Real-time save / roll alerts on.")];
    } else {
        [self flashStatus:TFTL(@"Đã tắt thông báo real-time.", @"Real-time alerts off.")];
    }
}

- (void)maybeDispatchRealTimeAlert {
    if (!_alertsEnabled || !_parsed.valid || ![self inMatch]) return;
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
        content.body = [NSString stringWithFormat:TFTL(@"%@\n🎯 Shop có: %@", @"%@\n🎯 In shop: %@"), U(_lastAdvice.alert_line), U(_lastAdvice.shop_hits)];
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

    NSMutableAttributedString *banner = [TFTRichText(U(_lastAdvice.alert_line), TFTRoundedFont(_fontSize - 2, UIFontWeightBold), UIColor.labelColor) mutableCopy];
    [banner appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n"]];
    [banner appendAttributedString:TFTRichText(U(_lastAdvice.detail_reason), TFTRoundedFont(_fontSize - 5, UIFontWeightRegular), UIColor.secondaryLabelColor)];
    if (_lastAdvice.shop_hits[0]) {
        [banner appendAttributedString:TFTRichText([NSString stringWithFormat:TFTL(@"\n🎯 Shop có tướng đội mẫu: %@", @"\n🎯 Comp units in shop: %@"), U(_lastAdvice.shop_hits)],
                                                   TFTRoundedFont(_fontSize - 4, UIFontWeightSemibold), [UIColor colorWithRed:1 green:0.75 blue:0.4 alpha:1])];
    }
    NSMutableParagraphStyle *bps = [NSMutableParagraphStyle new];
    bps.lineSpacing = 2;
    bps.paragraphSpacing = 4;
    [banner addAttribute:NSParagraphStyleAttributeName value:bps range:NSMakeRange(0, banner.length)];
    if (![self inMatch]) {
        NSString *ph = TFTLivePhase();
        NSString *msg = ph ? [NSString stringWithFormat:TFTL(@"%@ — chưa có thông tin trận", @"%@ — no game info yet"), TFTLivePhaseText(ph)]
                           : TFTL(@"Chưa có thông tin trận. Bật Live ở mục Ván của bạn rồi vào trận.", @"No game info yet. Start Live in Your game, then join a game.");
        banner = [[NSMutableAttributedString alloc] initWithString:msg attributes:@{NSFontAttributeName: TFTRoundedFont(_fontSize - 3, UIFontWeightSemibold),
                                                                                  NSForegroundColorAttributeName: UIColor.secondaryLabelColor}];
    }
    _econBanner.attributedText = banner;
    if (![self inMatch]) {
        _econBanner.backgroundColor = [UIColor colorWithWhite:1 alpha:0.05];
    } else if (_lastAdvice.action == TFT_ECON_ROLL_ALLIN || _lastAdvice.action == TFT_ECON_ROLL_SLOW) {
        _econBanner.backgroundColor = [UIColor colorWithRed:0.95 green:0.45 blue:0.20 alpha:0.22];
    } else if (_lastAdvice.action == TFT_ECON_LEVEL) {
        _econBanner.backgroundColor = [UIColor colorWithRed:0.25 green:0.55 blue:0.95 alpha:0.22];
    } else {
        _econBanner.backgroundColor = [UIColor colorWithRed:0.20 green:0.75 blue:0.45 alpha:0.18];
    }

    TFTGlobalCurrentLevel = [self effectiveLevel];
    TFTGlobalStateText = _parsed.valid ? [NSString stringWithFormat:@"vòng %d-%d, cấp %d, %d vàng, %d máu",
                                          _parsed.stage_major, _parsed.stage_minor, _parsed.level, _parsed.gold, _parsed.hp] : nil;
    if (TFTGlobalStateText && [self incomeEstimate] >= 0) {
        TFTGlobalStateText = [TFTGlobalStateText stringByAppendingFormat:TFTL(@", vòng sau dự kiến +%ld vàng%@", @", next round about +%ld gold%@"), (long)[self incomeEstimate],
                              _streak >= 2 ? [NSString stringWithFormat:TFTL(@", chuỗi thắng %ld", @", win streak %ld"), (long)_streak]
                              : (_streak <= -2 ? [NSString stringWithFormat:TFTL(@", chuỗi thua %ld", @", loss streak %ld"), (long)-_streak] : @"")];
    }
    if (TFTGlobalStateText && _bench.count) {
        NSMutableArray *bn = [NSMutableArray array];
        for (NSDictionary *b in _bench) [bn addObject:[b[@"item"] name]];
        TFTGlobalStateText = [TFTGlobalStateText stringByAppendingFormat:TFTL(@", trang bị đang có: %@", @", items held: %@"), [bn componentsJoinedByString:@", "]];
    }
    TFTGlobalInputText = _input.text ?: @"";
    _hudPreview.model = [self buildHUDModel];
    [_pip refreshFrame];
    [self scheduleAutoAI];
    if (!_autoAIRunning) [self updateAutoBox];
    [self maybeDispatchRealTimeAlert];
}

#pragma mark Level coach

- (TFTPiPOverlayController *)pipRef { return _pip; }

- (NSInteger)effectiveLevel {
    NSInteger L = _hudLevel;
    if (L <= 0) L = _parsed.valid && _parsed.level > 0 ? _parsed.level : (_guide.rollLevel ?: 8);
    return MIN(10, MAX(4, L));
}

- (void)stepLevel:(NSInteger)dir {
    _hudLevel = MIN(10, MAX(4, [self effectiveLevel] + dir));
    [self refreshHUDFromState];
    [_pip refreshFrame];
}

- (void)levelPicked:(NSNotification *)n {
    _hudLevel = [n.userInfo[@"level"] integerValue];
    [self refreshHUDFromState];
}

- (void)openBuilder {
    self.tabBarController.selectedIndex = 2;   // tab Build
}

- (void)followComp:(NSNotification *)n {
    TFTMetaComp *c = n.object;
    if ([c isKindOfClass:[TFTMetaComp class]]) {
        [self pickComp:c preset:-1];
        [self flashStatus:[NSString stringWithFormat:TFTL(@"Đang theo đội: %@", @"Now following: %@"), c.name]];
    }
}

- (void)screenStateArrived:(NSNotification *)n {
    NSDictionary *st = n.userInfo;
    if (![st[@"live"] boolValue]) return;
    NSString *r = [st[@"round"] isKindOfClass:NSString.class] ? st[@"round"] : nil;
    NSInteger g = st[@"gold"] ? [st[@"gold"] integerValue] : -1;
    NSInteger l = st[@"level"] ? [st[@"level"] integerValue] : -1;
    if (st[@"xpNeed"]) { _xpCur = [st[@"xp"] integerValue]; _xpNeed = [st[@"xpNeed"] integerValue]; }
    // Trận mới: đang tải vào trận / vừa tìm thấy trận, hoặc vòng quay về 1-x.
    NSString *phase = st[@"phase"];
    BOOL starting = [phase isEqualToString:@"loading"] || [phase isEqualToString:@"found"];
    if ((starting && (_gameWins + _gameLosses > 0 || _lastLiveRound)) ||
        (r && [r hasPrefix:@"1-"] && _lastLiveRound && ![_lastLiveRound hasPrefix:@"1-"])) {
        _lastLiveRound = nil;
        [_statePanel applyScreenRound:@"1-1" gold:0 level:1];   // xoá số của trận trước
        _gameWins = _gameLosses = 0;
        _streak = 0;
        _lastIncome = 0; _lastIncomeRound = nil; _awaitIncome = NO;
        _myScore = 0; [_oppScore removeAllObjects]; _tlMode = nil; _tlTarget = nil;
        _bench = nil; _benchCand = nil; _benchHits = 0; _benchSeq++;
        _liveShop = nil;
        [_oppHistory removeAllObjects];
        _oppRound = nil;
        _players = nil;
        _augOffer = nil;
        _lastResultRound = nil;
        _placementSaved = NO;
        _hudAIText = nil;
        _autoFullAnswer = nil;
    }
    // Vàng thực nhận: vàng ngay đầu vòng mới trừ vàng cuối vòng trước.
    if (r && _lastLiveRound && ![r isEqualToString:_lastLiveRound] && _statePanel.gold >= 0) {
        _goldBeforeRound = _statePanel.gold;
        _incomeRound = _lastLiveRound;
        _awaitIncome = YES;
        _roundChangedAt = CFAbsoluteTimeGetCurrent();
    }
    if (_awaitIncome && g >= 0) {
        CFAbsoluteTime dt = CFAbsoluteTimeGetCurrent() - _roundChangedAt;
        if (g != _goldBeforeRound || dt > 6) {
            NSInteger d = g - _goldBeforeRound;
            if (d > 0 && d <= 20) { _lastIncome = d; _lastIncomeRound = _incomeRound; }
            _awaitIncome = NO;
        } else if (dt > 12) _awaitIncome = NO;
    }
    if (r) _lastLiveRound = r;
    NSString *res = st[@"result"], *resRound = st[@"resultRound"];
    if ([res isKindOfClass:NSString.class] && [resRound isKindOfClass:NSString.class] && ![resRound isEqualToString:_lastResultRound]) {
        _lastResultRound = resRound;
        BOOL won = [res isEqualToString:@"win"];
        if (won) _gameWins++; else _gameLosses++;
        _streak = won ? MAX(0, _streak) + 1 : MIN(0, _streak) - 1;
        _parsed = tft_parse_state_text(_input.text.UTF8String ?: "");
        tft_predictor_record_round(&_predictor, &_parsed, won);
        [self savePredictorState];
    }
    NSInteger place = [st[@"placement"] integerValue];
    if (place >= 1 && place <= 8 && !_placementSaved) {
        _placementSaved = YES;
        [self savePlacement:place];
        [self flashStatus:[NSString stringWithFormat:TFTL(@"Đã tự ghi kết quả trận: hạng %ld.", @"Game result saved: #%ld."), (long)place]];
    }
    [NSUserDefaults.standardUserDefaults setObject:@{@"w": @(_gameWins), @"l": @(_gameLosses), @"r": _lastResultRound ?: @"", @"p": @(_placementSaved), @"s": @(_streak)} forKey:@"gameWL"];
    if ([self inMatch] && [st[@"inv"] isKindOfClass:NSString.class]) [self readBenchImage:st[@"inv"]];
    if ([self inMatch]) {
        [self readLobbyList:st[@"list"] mid:st[@"mid"] round:r];
        [self readBoardView:st[@"mid"] traits:st[@"traits"] round:r];
    }
    NSArray *shop = [self inMatch] ? [self matchShop:st[@"bottom"]] : @[];
    if (shop.count >= 2) {
        _shopMiss = 0;
        if (![shop isEqualToArray:_liveShop]) { _liveShop = shop; [_statePanel applyScreenShop:shop]; }
    } else if (_liveShop && ++_shopMiss >= 4) {
        _liveShop = nil;   // shop đã đóng
    }
    BOOL nowIn = [self inMatch];
    [_statePanel setLiveActive:nowIn];
    BOOL changedPanel = nowIn ? [_statePanel applyScreenRound:r gold:g level:l] : NO;   // ngoài trận: không nhận số
    CFAbsoluteTime tnow = CFAbsoluteTimeGetCurrent();
    // Làm mới HUD khi có thay đổi, và trong trận ít nhất mỗi 1.5 giây (hạng, máu, thẻ lõi, đối thủ).
    if (changedPanel) _lastHUDRefresh = tnow;
    else if (nowIn != _wasInMatch || [st[@"changed"] boolValue] || (nowIn && tnow - _lastHUDRefresh > 1.5)) { _lastHUDRefresh = tnow; [self refreshHUDFromState]; }
    _wasInMatch = nowIn;
    // Vừa bắt đầu Live trong app → tự bật HUD nổi để khi sang game vẫn thấy hướng dẫn.
    if (!_pip.isActive && !_autoPiPTried && UIApplication.sharedApplication.applicationState == UIApplicationStateActive) {
        _autoPiPTried = YES;
        if ([_pip startPiPWithError:nil]) [self updatePiPButton:YES];
    }
}

// Đang trong trận = Live đang chạy và vừa đọc được vòng đấu.
- (BOOL)inMatch {
    TFTScreenLink *L = [TFTScreenLink shared];
    return [TFTLivePhase() isEqualToString:@"match"] && [L.lastState[@"round"] isKindOfClass:NSString.class];
}

- (void)savePlacement:(NSInteger)place {
    NSMutableArray *h = [[NSUserDefaults.standardUserDefaults arrayForKey:@"placements"] mutableCopy] ?: [NSMutableArray array];
    [h addObject:@(place)];
    while (h.count > 100) [h removeObjectAtIndex:0];
    [NSUserDefaults.standardUserDefaults setObject:h forKey:@"placements"];
    _parsed = tft_parse_state_text(_input.text.UTF8String ?: "");
    tft_predictor_record_match(&_predictor, &_parsed, (int)place, 0);
    [self savePredictorState];
}

static NSString *FoldName(NSString *s) {
    NSString *f = [[s stringByFoldingWithOptions:NSDiacriticInsensitiveSearch | NSCaseInsensitiveSearch locale:nil] lowercaseString];
    f = [f stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
    NSMutableString *o = [NSMutableString string];
    for (NSUInteger i = 0; i < f.length; i++) { unichar c = [f characterAtIndex:i]; if (isalnum(c)) [o appendFormat:@"%C", c]; }
    return o;
}

static NSInteger EditDistance(NSString *a, NSString *b) {
    NSUInteger n = a.length, m = b.length;
    if (labs((long)n - (long)m) > 2) return 99;
    NSMutableArray<NSNumber *> *prev = [NSMutableArray array], *cur = [NSMutableArray array];
    for (NSUInteger j = 0; j <= m; j++) [prev addObject:@(j)];
    for (NSUInteger i = 1; i <= n; i++) {
        [cur removeAllObjects];
        [cur addObject:@(i)];
        for (NSUInteger j = 1; j <= m; j++) {
            NSInteger c = [a characterAtIndex:i - 1] == [b characterAtIndex:j - 1] ? 0 : 1;
            [cur addObject:@(MIN(MIN(prev[j].integerValue + 1, cur[j - 1].integerValue + 1), prev[j - 1].integerValue + c))];
        }
        prev = [cur mutableCopy];
    }
    return prev[m].integerValue;
}

// Dò tên tướng trong chữ đọc được ở phần dưới màn hình (thẻ shop có tên tướng). Trả về tên theo thứ tự trái → phải.
- (NSArray<NSString *> *)matchShop:(id)bottom {
    if (![bottom isKindOfClass:NSArray.class]) return @[];
    NSArray *champs = [TFTMetaStore.shared allChampions];
    if (!champs.count) return @[];
    NSMutableArray *hits = [NSMutableArray array];
    NSMutableSet *used = [NSMutableSet set];
    for (NSArray *e in bottom) {
        if (![e isKindOfClass:NSArray.class] || e.count < 3) continue;
        NSString *t = FoldName(e[0]);
        if (t.length < 2) continue;
        NSString *best = nil;
        for (NSDictionary *c in champs) {
            NSString *cn = FoldName(c[@"name"]);
            if (cn.length < 2) continue;
            if (FuzzyName(t, cn)) { best = c[@"name"]; break; }
        }
        if (best && ![used containsObject:best]) { [used addObject:best]; [hits addObject:@[best, e[1]]]; }
    }
    [hits sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [a[1] compare:b[1]]; }];
    NSMutableArray *names = [NSMutableArray array];
    for (NSArray *h in hits) if (names.count < 5) [names addObject:h[0]];
    if (names.count >= 2) return names;
    // Không khớp bảng tên (mùa / chế độ mới): lấy dòng tên ở đáy mỗi thẻ shop (dưới dòng tộc/hệ).
    NSMutableArray *raw = [NSMutableArray array];
    NSCharacterSet *digits = NSCharacterSet.decimalDigitCharacterSet;
    for (NSArray *e in bottom) {
        if (![e isKindOfClass:NSArray.class] || e.count < 3) continue;
        double y = [e[2] doubleValue];
        if (y < 0.60 || y > 0.705) continue;
        NSString *t = [[e[0] componentsSeparatedByCharactersInSet:digits] componentsJoinedByString:@""];
        t = [t stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" @©®•·-_.,:;|"]];
        if (FoldName(t).length < 3) continue;
        [raw addObject:@[t, e[1]]];
    }
    [raw sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [a[1] compare:b[1]]; }];
    NSMutableArray *rn = [NSMutableArray array];
    for (NSArray *r in raw) if (rn.count < 5) [rn addObject:r[0]];
    return rn.count >= 2 ? rn : names;
}

// Danh sách người chơi bên phải: tên ở trên, máu ngay dưới. Trả về theo thứ tự trên → dưới.
- (NSArray<NSDictionary *> *)parsePlayerList:(id)list {
    if (![list isKindOfClass:NSArray.class]) return @[];
    NSMutableArray *names = [NSMutableArray array], *nums = [NSMutableArray array];
    NSRegularExpression *numRe = [NSRegularExpression regularExpressionWithPattern:@"^\\D{0,3}\\s*(\\d{1,3})\\s*$" options:0 error:nil];
    for (NSArray *e in list) {
        if (![e isKindOfClass:NSArray.class] || e.count < 3) continue;
        NSString *t = e[0];
        NSTextCheckingResult *m = [numRe firstMatchInString:t options:0 range:NSMakeRange(0, t.length)];
        if (m) { NSInteger hp = [[t substringWithRange:[m rangeAtIndex:1]] integerValue]; if (hp <= 100) [nums addObject:@[@(hp), e[2]]]; }
        else if (FoldName(t).length >= 3) [names addObject:@[t, e[2]]];
    }
    NSMutableArray *out = [NSMutableArray array];
    for (NSArray *n in names) {
        double ny = [n[1] doubleValue];
        NSInteger hp = -1; double best = 1;
        for (NSArray *h in nums) {
            double d = ny - [h[1] doubleValue];   // máu nằm ngay dưới tên
            if (d > 0 && d < 0.07 && d < best) { best = d; hp = [h[0] integerValue]; }
        }
        [out addObject:@{@"name": n[0], @"hp": @(hp), @"y": n[1]}];
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [b[@"y"] compare:a[@"y"]]; }];
    return out;
}

// So tên đọc được với tên chuẩn: khớp hẳn (kể cả tên 2 chữ như Vi), sai ít ký tự, hoặc một bên chứa bên kia.
static BOOL FuzzyName(NSString *t, NSString *n) {
    if (!t.length || !n.length) return NO;
    if ([t isEqualToString:n]) return YES;
    if (t.length < 3 || n.length < 3) return NO;
    NSUInteger m = MIN(t.length, n.length);
    if (m >= 6 && ([t containsString:n] || [n containsString:t]) && (double)m / MAX(t.length, n.length) >= 0.7) return YES;
    NSInteger allow = m >= 12 ? 2 : (m >= 5 ? 1 : 0);
    return allow > 0 && EditDistance(t, n) <= allow;
}

- (BOOL)name:(NSString *)a matches:(NSString *)b {
    NSString *x = FoldName(a), *y = FoldName(b);
    if (x.length < 3 || y.length < 3) return NO;
    return [x isEqualToString:y] || (MIN(x.length, y.length) >= 5 && EditDistance(x, y) <= 1);
}

- (void)readLobbyList:(id)list mid:(id)mid round:(NSString *)round {
    NSArray *midArr = [mid isKindOfClass:NSArray.class] ? mid : @[];
    // Chọn trang bị / chọn lõi: đọc độc lập, không cần danh sách người chơi.
    [self readItemOffer:midArr];
    [self readAugmentOffer:midArr];
    NSArray *players = [self parsePlayerList:list];
    if (players.count >= 2) _players = players;
    if (!_players.count) return;
    // Tên xuất hiện giữa màn hình: tên của bạn (luôn trên bàn của bạn) và đối thủ khi giao tranh.
    NSMutableArray *onBoard = [NSMutableArray array];
    for (NSArray *e in midArr) {
        if (![e isKindOfClass:NSArray.class] || e.count < 1) continue;
        for (NSDictionary *p in _players) if ([self name:e[0] matches:p[@"name"]]) { [onBoard addObject:p[@"name"]]; break; }
    }
    for (NSString *n in onBoard) _nameSeen[n] = @([_nameSeen[n] integerValue] + 1);
    NSString *top = nil; NSInteger topN = 0;
    for (NSString *n in _nameSeen) if (_nameSeen[n].integerValue > topN) { topN = _nameSeen[n].integerValue; top = n; }
    if (top && topN >= 4 && ![top isEqualToString:_ownName] && ![NSUserDefaults.standardUserDefaults boolForKey:@"ownNameManual"]) {
        _ownName = top;
        [NSUserDefaults.standardUserDefaults setObject:top forKey:@"ownName"];
        [self updateOwnNameButton];
    }
    // Đối thủ vòng này: chỉ ghi khi tên bạn VÀ tên người kia cùng hiện giữa màn hình (đang giao tranh),
    // không ghi lúc bạn đi xem sân người khác. Cần thấy ≥ 3 khung hình trong cùng vòng mới chốt.
    NSArray *rparts = [round componentsSeparatedByString:@"-"];
    BOOL pvpRound = rparts.count == 2 && [rparts[0] integerValue] >= 2 && [rparts[1] integerValue] != 4 && [rparts[1] integerValue] != 7;
    BOOL ownHere = NO;
    for (NSString *n in onBoard) if (_ownName && [self name:n matches:_ownName]) ownHere = YES;
    if (_ownName && pvpRound && ownHere && ![round isEqualToString:_oppRound]) {
        if (![round isEqualToString:_oppCountRound]) { _oppCountRound = round; _oppCounts = [NSMutableDictionary dictionary]; }
        for (NSString *n in onBoard) {
            if ([self name:n matches:_ownName]) continue;
            NSInteger c = [_oppCounts[n] integerValue] + 1;
            _oppCounts[n] = @(c);
            if (c >= 3) {
                [_oppHistory addObject:n];
                while (_oppHistory.count > 12) [_oppHistory removeObjectAtIndex:0];
                _oppRound = round;
                [NSUserDefaults.standardUserDefaults setObject:_oppHistory forKey:@"oppHistory"];
                break;
            }
        }
    }
    // Máu của bạn → bảng Ván của bạn.
    NSInteger myHP = [self myHP];
    if (myHP >= 0 && myHP != _statePanel.hp) { _statePanel.hp = myHP; [_statePanel save]; }
}

- (NSInteger)myPlace {
    for (NSUInteger i = 0; i < _players.count; i++) if (_ownName && [self name:_players[i][@"name"] matches:_ownName]) return (NSInteger)i + 1;
    return 0;
}

- (NSInteger)myHP {
    for (NSDictionary *p in _players) if (_ownName && [self name:p[@"name"] matches:_ownName]) return [p[@"hp"] integerValue];
    return -1;
}

// Xác suất gặp từng đối thủ vòng sau (tổng = 100%). Theo luật ghép cặp: không gặp lại
// những người vừa gặp gần đây (khoảng nửa số đối thủ còn sống); số còn lại chia đều,
// người lâu chưa gặp nhỉnh hơn một chút. Trả về [{name, rank, p}], p giảm dần. Chưa có lịch sử: nil.
- (NSArray<NSDictionary *> *)opponentOdds {
    if (_players.count < 3 || !_ownName || !_oppHistory.count) return nil;
    NSMutableArray *opps = [NSMutableArray array];
    for (NSUInteger i = 0; i < _players.count; i++) {
        NSString *n = _players[i][@"name"];
        if ([self name:n matches:_ownName] || [_players[i][@"hp"] integerValue] == 0) continue;
        [opps addObject:@{@"name": n, @"rank": @(i + 1)}];
    }
    if (!opps.count) return nil;
    NSInteger window = (NSInteger)opps.count / 2;   // 7 đối thủ → 3 người vừa gặp bị loại
    // Những người vừa gặp gần nhất (khác nhau), mới nhất trước.
    NSMutableArray *recent = [NSMutableArray array];
    for (NSInteger k = (NSInteger)_oppHistory.count - 1; k >= 0 && (NSInteger)recent.count < window; k--) {
        NSString *h = _oppHistory[k];
        BOOL dup = NO;
        for (NSString *r in recent) if ([self name:r matches:h]) { dup = YES; break; }
        if (!dup) [recent addObject:h];
    }
    NSMutableArray *rows = [NSMutableArray array];
    double total = 0;
    for (NSDictionary *o in opps) {
        BOOL blocked = NO;
        for (NSString *r in recent) if ([self name:r matches:o[@"name"]]) { blocked = YES; break; }
        if (blocked) continue;
        NSInteger since = -1;
        for (NSInteger k = (NSInteger)_oppHistory.count - 1; k >= 0; k--)
            if ([self name:_oppHistory[k] matches:o[@"name"]]) { since = (NSInteger)_oppHistory.count - 1 - k; break; }
        double w = since < 0 ? 1.15 : 1.0 + MIN(0.15, since * 0.03);
        total += w;
        [rows addObject:[@{@"name": o[@"name"], @"rank": o[@"rank"], @"w": @(w)} mutableCopy]];
    }
    if (!rows.count || total <= 0) return nil;
    for (NSMutableDictionary *r in rows) r[@"p"] = @([r[@"w"] doubleValue] / total);
    [rows sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [b[@"p"] compare:a[@"p"]]; }];
    return rows;
}

// "⚔ Top 3 34% · Top 6 33% · Top 1 33%": người có thể gặp vòng sau (tối đa 3), tổng các người = 100%.
- (NSString *)nextOpponentLine {
    NSArray *odds = [self opponentOdds];
    if (!odds.count) return nil;
    NSMutableArray *parts = [NSMutableArray array];
    for (NSDictionary *r in odds) {
        if (parts.count >= 3) break;
        [parts addObject:[NSString stringWithFormat:@"Top %@ %.0f%%", r[@"rank"], 100.0 * [r[@"p"] doubleValue]]];
    }
    if (odds.count > 3) [parts addObject:[NSString stringWithFormat:TFTL(@"+%lu người", @"+%lu more"), (unsigned long)(odds.count - 3)]];
    return [parts componentsJoinedByString:@" · "];
}

// Hàng đồ bên trái: nhận diện bằng hình ở luồng nền (so với icon MetaTFT). Nhận khi 2 lần liên tiếp giống nhau.
- (void)readBenchImage:(NSString *)b64 {
    TFTItemVision *v = TFTItemVision.shared;
    if (!v.ready) { [TFTMetaStore.shared ensureLookup:^{ [v prepare]; }]; return; }
    NSData *d = [[NSData alloc] initWithBase64EncodedString:b64 options:0];
    if (!d.length) return;
    NSUInteger seq = ++_benchSeq;
    __weak typeof(self) weakSelf = self;
    [v recognizeBenchData:d completion:^(NSArray<NSDictionary *> *found) {
        typeof(self) me = weakSelf;
        if (!me || seq != me->_benchSeq) return;
        NSMutableArray *names = [NSMutableArray array];
        for (NSDictionary *f in found) [names addObject:[f[@"item"] name]];
        NSString *sig = [names componentsJoinedByString:@"|"];
        if ([sig isEqualToString:me->_benchCand]) {
            NSMutableArray *oldNames = [NSMutableArray array];
            for (NSDictionary *b in me->_bench) {
                NSString *nm = [b[@"item"] name];
                if (nm) [oldNames addObject:nm];
            }
            if (++me->_benchHits >= 2 && ![sig isEqualToString:[oldNames componentsJoinedByString:@"|"]]) {
                me->_bench = found;
                [me refreshHUDFromState];
            }
        } else {
            me->_benchCand = sig;
            me->_benchHits = 1;
        }
    }];
}

// Đồ đội cần: tên gọn → tướng (đồ của đội meta, carry trước, rồi đồ gợi ý lolchess).
- (NSDictionary<NSString *, NSString *> *)wantedItems {
    NSMutableDictionary *want = [NSMutableDictionary dictionary];
    NSDictionary *cat = [TFTMetaStore.shared itemCatalog];
    NSMutableArray *units = [NSMutableArray arrayWithArray:_selectedComp.units ?: @[]];
    NSString *carry = _selectedComp.carryName;
    [units sortUsingComparator:^NSComparisonResult(TFTMetaUnit *a, TFTMetaUnit *b) {
        return [a.name isEqualToString:carry] ? NSOrderedAscending : ([b.name isEqualToString:carry] ? NSOrderedDescending : NSOrderedSame);
    }];
    for (TFTMetaUnit *u in units) for (TFTMetaItem *it in u.items) if (!want[FoldName(it.name)]) want[FoldName(it.name)] = u.name;
    for (TFTMetaUnit *u in units) {
        for (NSString *k in [TFTMetaStore.shared recommendedItemKeysForChampionName:u.name]) {
            NSString *bare = [k hasPrefix:@"DA_"] ? [k substringFromIndex:3] : k;
            for (NSString *g in cat) for (TFTMetaItem *it in cat[g]) {
                NSString *ik = [it.key hasPrefix:@"DA_"] ? [it.key substringFromIndex:3] : it.key;
                if ([ik caseInsensitiveCompare:bare] == NSOrderedSame && !want[FoldName(it.name)]) want[FoldName(it.name)] = u.name;
            }
        }
    }
    return want;
}

// Gợi ý ghép đồ từ món thành phần đang có trên hàng đồ.
- (NSString *)benchLine {
    if (!_bench.count) return nil;
    NSMutableArray *names = [NSMutableArray array], *comps = [NSMutableArray array];
    for (NSDictionary *b in _bench) { [names addObject:[b[@"item"] name]]; if ([b[@"group"] isEqualToString:@"component"]) [comps addObject:b[@"item"]]; }
    NSMutableString *line = [NSMutableString stringWithFormat:TFTL(@"🎒 Đồ: %@", @"🎒 Items: %@"), [names componentsJoinedByString:@", "]];
    if (comps.count >= 2 && _selectedComp) {
        NSDictionary *want = [self wantedItems];
        NSString *carry = _selectedComp.carryName;
        TFTMetaItem *bestItem = nil; NSString *bestWho = nil; TFTMetaItem *ba = nil, *bb = nil; NSInteger bestScore = -1;
        for (TFTMetaItem *full in [TFTMetaStore.shared itemCatalog][@"normal"]) {
            if (full.components.count != 2) continue;
            NSString *k1 = full.components[0].key, *k2 = full.components[1].key;
            for (NSUInteger i = 0; i < comps.count; i++) for (NSUInteger j = i + 1; j < comps.count; j++) {
                TFTMetaItem *a = comps[i], *b = comps[j];
                BOOL ok = ([a.key isEqualToString:k1] && [b.key isEqualToString:k2]) || ([a.key isEqualToString:k2] && [b.key isEqualToString:k1]);
                if (!ok) continue;
                NSString *who = want[FoldName(full.name)];
                NSInteger sc = who ? ([who isEqualToString:carry] ? 3 : 2) : 0;
                if (sc > bestScore) { bestScore = sc; bestItem = full; bestWho = who; ba = a; bb = b; }
            }
        }
        if (bestItem && bestScore > 0)
            [line appendFormat:TFTL(@" · Ghép %@ + %@ = %@ (cho %@)", @" · Combine %@ + %@ = %@ (for %@)"), ba.name, bb.name, bestItem.name, bestWho];
        else if (bestItem)
            [line appendString:TFTL(@" · Chưa ghép được món đội cần, giữ thành phần", @" · No comp item yet, hold components")];
    }
    return line;
}

// Màn "Chọn Một" trang bị (Tạo Tác, Ánh Sáng, rương đồ, đồ thường): dò tên, xếp hạng theo đội đang theo.
- (void)readItemOffer:(NSArray *)midArr {
    NSDictionary *cat = [TFTMetaStore.shared itemCatalog];
    if (!cat.count) return;
    NSMutableDictionary<NSString *, NSArray *> *byName = [NSMutableDictionary dictionary];   // tên gọn → [item, nhóm]
    for (NSString *group in cat) for (TFTMetaItem *it in cat[group]) byName[FoldName(it.name)] = @[it, group];
    NSMutableArray *found = [NSMutableArray array];
    NSMutableSet *used = [NSMutableSet set];
    for (NSArray *e in midArr) {
        if (![e isKindOfClass:NSArray.class] || e.count < 3) continue;
        NSString *t = FoldName(e[0]);
        if (t.length < 4) continue;
        NSArray *hit = byName[t];
        BOOL exact = hit != nil;
        if (!hit) for (NSString *k in byName) if (FuzzyName(t, k)) { hit = byName[k]; break; }
        if (!hit || [used containsObject:[hit[0] name]]) continue;
        [used addObject:[hit[0] name]];
        [found addObject:@{@"item": hit[0], @"group": hit[1], @"x": e[1], @"y": e[2], @"exact": @(exact)}];
    }
    if (found.count < 2) return;
    // Chỉ giữ tên nằm cùng hàng thẻ (tên các lựa chọn thẳng hàng), ưu tiên hàng có nhiều tên khớp chính xác.
    NSDictionary *bestRow = nil; NSUInteger bestCount = 0;
    for (NSDictionary *f in found) {
        NSUInteger c = 0;
        for (NSDictionary *g in found) if (fabs([g[@"y"] doubleValue] - [f[@"y"] doubleValue]) < 0.04) c += [g[@"exact"] boolValue] ? 2 : 1;
        if (c > bestCount) { bestCount = c; bestRow = f; }
    }
    NSMutableArray *row = [NSMutableArray array];
    for (NSDictionary *g in found) if (fabs([g[@"y"] doubleValue] - [bestRow[@"y"] doubleValue]) < 0.04) [row addObject:g];
    found = row;
    if (found.count < 2) return;
    double minX = 1, maxX = 0;
    for (NSDictionary *f in found) { minX = MIN(minX, [f[@"x"] doubleValue]); maxX = MAX(maxX, [f[@"x"] doubleValue]); }
    if (maxX - minX < 0.15) return;   // các lựa chọn trải ngang màn hình
    // Đồ của đội: đồ đang có trong đội meta (carry trước) + đồ gợi ý lolchess cho carry.
    NSMutableDictionary<NSString *, NSString *> *want = [NSMutableDictionary dictionary];   // tên gọn → cho ai
    for (TFTMetaUnit *u in _selectedComp.units) for (TFTMetaItem *it in u.items) if (!want[FoldName(it.name)]) want[FoldName(it.name)] = u.name;
    for (TFTMetaUnit *u in _selectedComp.units) {
        for (NSString *k in [TFTMetaStore.shared recommendedItemKeysForChampionName:u.name]) {
            NSString *bare = [k hasPrefix:@"DA_"] ? [k substringFromIndex:3] : k;
            for (NSString *g in cat) for (TFTMetaItem *it in cat[g]) {
                NSString *ik = [it.key hasPrefix:@"DA_"] ? [it.key substringFromIndex:3] : it.key;
                if ([ik caseInsensitiveCompare:bare] == NSOrderedSame && !want[FoldName(it.name)]) want[FoldName(it.name)] = u.name;
            }
        }
    }
    NSString *carry = _selectedComp.carryName;
    // Món thành phần: có ghép được món đội cần không (carry trước)?
    NSMutableDictionary<NSString *, NSArray *> *craft = [NSMutableDictionary dictionary];   // khoá thành phần → [món, tướng]
    for (TFTMetaItem *full in cat[@"normal"]) {
        NSString *who = want[FoldName(full.name)];
        if (!who) continue;
        for (TFTMetaItem *c in full.components) {
            NSArray *cur = craft[c.key];
            if (!cur || ([who isEqualToString:carry] && ![cur[1] isEqualToString:carry])) craft[c.key] = @[full, who];
        }
    }
    NSMutableArray *ranked = [NSMutableArray array];
    for (NSDictionary *f in found) {
        TFTMetaItem *it = f[@"item"];
        NSString *who = want[FoldName(it.name)];
        NSInteger score = who ? ([who isEqualToString:carry] ? 100 : 90) : 0;
        if (!score && [f[@"group"] isEqualToString:@"component"] && craft[it.key]) {
            NSArray *cr = craft[it.key];
            score = [cr[1] isEqualToString:carry] ? 85 : 75;
            who = [NSString stringWithFormat:TFTL(@"%@ để ghép %@", @"%@ to build %@"), cr[1], [cr[0] name]];
        }
        if (!score) score = [f[@"group"] isEqualToString:@"radiant"] ? 60 : [f[@"group"] isEqualToString:@"artifact"] ? 50 : [f[@"group"] isEqualToString:@"normal"] ? 40 : 30;
        NSString *why = who ? ([who containsString:TFTL(@"để ghép", @"to build")] ? [NSString stringWithFormat:TFTL(@"cho %@", @"for %@"), who] : [NSString stringWithFormat:TFTL(@"cho %@", @"for %@"), who])
                            : ([f[@"group"] isEqualToString:@"emblem"] ? TFTL(@"Ấn — chỉ lấy nếu hợp tộc đội", @"emblem — only if it fits") :
                               carry.length ? [NSString stringWithFormat:TFTL(@"đưa %@", @"give to %@"), carry] : @"");
        [ranked addObject:@{@"name": it.name, @"score": @(score), @"why": why}];
    }
    [ranked sortUsingComparator:^NSComparisonResult(NSDictionary *x, NSDictionary *y) { return [y[@"score"] compare:x[@"score"]]; }];
    _itemOffer = ranked;
    _itemOfferAt = CFAbsoluteTimeGetCurrent();
    _augOffer = nil;   // đang chọn trang bị, không phải chọn lõi
}

// Thẻ lõi đang chọn: dò tên trong chữ giữa màn hình, xếp hạng theo đội đang theo rồi theo bậc MetaTFT.
- (void)readAugmentOffer:(NSArray *)midArr {
    NSArray *augs = [TFTMetaStore.shared allAugments];
    if (!augs.count) return;
    NSMutableArray *found = [NSMutableArray array];
    NSMutableSet *used = [NSMutableSet set];
    for (NSArray *e in midArr) {
        if (![e isKindOfClass:NSArray.class] || e.count < 3) continue;
        NSString *t = FoldName(e[0]);
        if (t.length < 4) continue;
        for (NSDictionary *a in augs) {
            NSString *an = FoldName(a[@"name"]);
            if (an.length < 4) continue;
            if (FuzzyName(t, an)) {
                if (![used containsObject:a[@"name"]]) { [used addObject:a[@"name"]]; [found addObject:@{@"aug": a, @"x": e[1]}]; }
                break;
            }
        }
    }
    if (found.count < 2) return;
    if (_itemOffer.count && CFAbsoluteTimeGetCurrent() - _itemOfferAt < 3) return;   // màn đang là chọn trang bị
    double minX = 1, maxX = 0;
    for (NSDictionary *f in found) { minX = MIN(minX, [f[@"x"] doubleValue]); maxX = MAX(maxX, [f[@"x"] doubleValue]); }
    if (maxX - minX < 0.2) return;   // 3 thẻ trải ngang màn hình, không phải 1 dòng chữ
    NSArray *compAugs = _guide.augments ?: @[];
    NSMutableArray *ranked = [NSMutableArray array];
    for (NSDictionary *f in found) {
        NSDictionary *a = f[@"aug"];
        NSInteger score = 0; NSString *why = @"";
        for (NSUInteger i = 0; i < compAugs.count; i++) {
            TFTMetaItem *ca = compAugs[i];
            if ([self name:ca.name matches:a[@"name"]] || [ca.key isEqualToString:a[@"key"]]) { score = 100 - (NSInteger)i; why = TFTL(@"hợp đội", @"fits comp"); break; }
        }
        if (!score) {
            NSString *t = [a[@"tier"] uppercaseString];
            score = [t hasPrefix:@"S"] ? 50 : [t hasPrefix:@"A"] ? 40 : [t hasPrefix:@"B"] ? 30 : [t hasPrefix:@"C"] ? 20 : 10;
            if ([a[@"tier"] length]) why = [NSString stringWithFormat:TFTL(@"bậc %@", @"tier %@"), a[@"tier"]];
        }
        [ranked addObject:@{@"name": a[@"name"], @"score": @(score), @"why": why}];
    }
    [ranked sortUsingComparator:^NSComparisonResult(NSDictionary *x, NSDictionary *y) { return [y[@"score"] compare:x[@"score"]]; }];
    _augOffer = ranked;
    _augOfferAt = CFAbsoluteTimeGetCurrent();
}

// Lời khuyên shop: mua tướng của đội, giữ tướng để lên sao, giữ chặn carry meta khi dư vàng.
- (NSString *)shopAdviceLine {
    if (_liveShop.count < 2 || !_selectedComp) return nil;
    NSMutableSet *mine = [NSMutableSet set];
    for (TFTMetaUnit *u in _selectedComp.units) [mine addObject:FoldName(u.name)];
    for (NSNumber *L in @[@4, @5, @6, @7, @8, @9, @10]) for (TFTMetaUnit *u in [_guide boardForLevel:L.integerValue]) [mine addObject:FoldName(u.name)];
    NSMutableSet *metaCarries = [NSMutableSet set];
    for (TFTMetaComp *c in TFTMetaStore.shared.comps) {
        if (([c.tier isEqualToString:@"S"] || [c.tier isEqualToString:@"A"]) && c.carryName.length && ![c.compId isEqualToString:_selectedComp.compId])
            [metaCarries addObject:FoldName(c.carryName)];
    }
    NSInteger gold = _parsed.valid ? _parsed.gold : _statePanel.gold;
    NSMutableArray *buy = [NSMutableArray array], *deny = [NSMutableArray array];
    for (NSString *n in _liveShop) {
        NSString *f = FoldName(n);
        if ([mine containsObject:f]) [buy addObject:n];
        else if (gold >= 50 && [metaCarries containsObject:f]) [deny addObject:n];
    }
    NSMutableArray *parts = [NSMutableArray array];
    if (buy.count) [parts addObject:[NSString stringWithFormat:TFTL(@"🛒 Mua %@", @"🛒 Buy %@"), [buy componentsJoinedByString:@", "]]];
    else [parts addObject:[NSString stringWithFormat:TFTL(@"🛒 Shop (%@) không có tướng của đội", @"🛒 Shop (%@) has no comp units"), [_liveShop componentsJoinedByString:@", "]]];
    if (deny.count) [parts addObject:[NSString stringWithFormat:TFTL(@"🛡 giữ chặn %@", @"🛡 hold to deny %@"), [deny componentsJoinedByString:@", "]]];
    // Giữ vàng / roll / lên cấp theo bộ tư vấn kinh tế.
    NSString *econ = nil;
    switch (_lastAdvice.action) {
        case TFT_ECON_ROLL_ALLIN: econ = TFTL(@"🔄 Roll mạnh tìm tướng chủ lực", @"🔄 Roll down for your carries"); break;
        case TFT_ECON_ROLL_SLOW: econ = [NSString stringWithFormat:TFTL(@"🔄 Roll chậm, giữ trên %ld vàng", @"🔄 Slow roll above %ld gold"), (long)MIN(50, (gold / 10) * 10)]; break;
        case TFT_ECON_LEVEL: econ = TFTL(@"⬆️ Mua XP lên cấp", @"⬆️ Buy XP"); break;
        default: econ = buy.count ? TFTL(@"rồi giữ vàng lấy lãi", @"then save for interest") : TFTL(@"💰 Giữ vàng, không roll", @"💰 Save gold, don't roll"); break;
    }
    [parts addObject:econ];
    return [parts componentsJoinedByString:@" · "];
}

// Lãi vàng thời gian thực: 5 cơ bản + lãi (1 mỗi 10 vàng, tối đa 5) + chuỗi thắng/thua (+1 nếu thắng vòng PvP).
- (NSInteger)incomeEstimate {
    NSInteger gold = _parsed.valid ? _parsed.gold : _statePanel.gold;
    if (gold < 0) return -1;
    NSInteger interest = MIN(5, gold / 10);
    NSInteger s = labs((long)_streak);
    NSInteger streakBonus = s >= 5 ? 3 : (s == 4 ? 2 : (s >= 2 ? 1 : 0));
    return 5 + interest + streakBonus;
}

- (NSString *)incomeShort {
    NSInteger inc = [self incomeEstimate];
    if (inc < 0) return nil;
    NSString *st = _streak > 0 ? [NSString stringWithFormat:TFTL(@"🔥 Thắng %ld", @"🔥 W%ld"), (long)_streak]
                 : (_streak < 0 ? [NSString stringWithFormat:TFTL(@"❄️ Thua %ld", @"❄️ L%ld"), (long)-_streak] : TFTL(@"Chưa chuỗi", @"No streak"));
    return [NSString stringWithFormat:TFTL(@"%@ · +%ld vàng/vòng", @"%@ · +%ld gold/round"), st, (long)inc];
}

- (NSString *)incomeLine {
    NSInteger gold = _parsed.valid ? _parsed.gold : _statePanel.gold;
    NSInteger inc = [self incomeEstimate];
    if (inc < 0) return nil;
    NSInteger interest = MIN(5, gold / 10);
    NSInteger sa = labs((long)_streak);
    NSInteger sb = sa >= 5 ? 3 : (sa == 4 ? 2 : (sa >= 2 ? 1 : 0));
    NSMutableArray *lines = [NSMutableArray array];
    // Dòng 1: chuỗi + vàng thực nhận vòng trước
    NSMutableArray *l1 = [NSMutableArray array];
    if (_streak > 0) [l1 addObject:[NSString stringWithFormat:TFTL(@"🔥 Chuỗi thắng %ld", @"🔥 Win streak %ld"), (long)_streak]];
    else if (_streak < 0) [l1 addObject:[NSString stringWithFormat:TFTL(@"❄️ Chuỗi thua %ld", @"❄️ Loss streak %ld"), (long)-_streak]];
    else [l1 addObject:TFTL(@"Chưa có chuỗi", @"No streak")];
    if (_lastIncome > 0 && _lastIncomeRound.length)
        [l1 addObject:[NSString stringWithFormat:TFTL(@"vòng %@ nhận +%ld vàng", @"got +%2$ld gold in %1$@"), _lastIncomeRound, (long)_lastIncome]];
    [lines addObject:[l1 componentsJoinedByString:@" · "]];
    // Dòng 2: cách tính vàng cuối vòng
    NSString *calc = [NSString stringWithFormat:TFTL(@"💰 Cuối vòng: 5 cơ bản + %ld lãi%@ = +%ld (+1 nếu thắng)", @"💰 End of round: 5 base + %ld interest%@ = +%ld (+1 if you win)"),
                      (long)interest, sb ? [NSString stringWithFormat:TFTL(@" + %ld chuỗi", @" + %ld streak"), (long)sb] : @"", (long)inc];
    if (gold < 50) calc = [calc stringByAppendingFormat:TFTL(@" · thiếu %ld tới mốc %ld", @" · %ld to %ld"), (long)(10 - gold % 10), (long)((gold / 10 + 1) * 10)];
    [lines addObject:calc];
    return [lines componentsJoinedByString:@"\n"];
}

// Điểm sức mạnh từ bảng tộc/hệ bên trái: mỗi mốc kích hoạt cộng điểm, mốc cao cộng nhiều hơn.
- (double)traitScore:(id)traits {
    if (![traits isKindOfClass:NSArray.class]) return -1;
    NSDictionary *bp = [TFTMetaStore.shared traitBreakpoints];
    NSMutableDictionary *byFold = [NSMutableDictionary dictionary];
    for (NSString *n in bp) byFold[FoldName(n)] = bp[n];
    NSRegularExpression *cnt = [NSRegularExpression regularExpressionWithPattern:@"(\\d{1,2})\\s*/\\s*(\\d{1,2})" options:0 error:nil];
    NSArray *sorted = [traits sortedArrayUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [b[2] compare:a[2]]; }];
    double score = 0; NSInteger found = 0;
    for (NSUInteger i = 0; i < sorted.count; i++) {
        NSString *t = sorted[i][0];
        NSArray *mins = nil;
        NSString *f = FoldName(t);
        for (NSString *k in byFold) if (FuzzyName(f, k)) { mins = byFold[k]; break; }
        if (!mins) continue;
        // số đếm "a/b" ngay dưới tên tộc/hệ (hoặc cùng dòng)
        NSInteger a = -1;
        for (NSUInteger j = i; j < MIN(sorted.count, i + 3) && a < 0; j++) {
            NSString *c = sorted[j][0];
            if (j > i && [sorted[i][2] doubleValue] - [sorted[j][2] doubleValue] > 0.07) break;
            NSTextCheckingResult *m = [cnt firstMatchInString:c options:0 range:NSMakeRange(0, c.length)];
            if (m) a = [[c substringWithRange:[m rangeAtIndex:1]] integerValue];
        }
        if (a < 0) continue;
        found++;
        NSInteger tier = 0;
        for (NSNumber *mn in mins) if (a >= mn.integerValue) tier++;
        BOOL unique = mins.count == 1 && [mins[0] integerValue] == 1;
        score += unique ? 0.6 : tier * (1.0 + 0.5 * tier);
    }
    return found ? score : -1;
}

// Sân đang xem: chỉ tên bạn = sân bạn; chỉ tên đối thủ = đang xem sân họ; cả hai = đang giao tranh.
- (void)readBoardView:(id)mid traits:(id)traits round:(NSString *)round {
    if (!_ownName || !_players.count) return;
    if (!_oppScore) _oppScore = [NSMutableDictionary dictionary];
    NSArray *midArr = [mid isKindOfClass:NSArray.class] ? mid : @[];
    BOOL own = NO; NSString *opp = nil;
    for (NSArray *e in midArr) {
        if (![e isKindOfClass:NSArray.class] || !e.count) continue;
        if ([self name:e[0] matches:_ownName]) { own = YES; continue; }
        for (NSDictionary *p in _players) if ([self name:e[0] matches:p[@"name"]]) { opp = p[@"name"]; break; }
    }
    double ts = [self traitScore:traits];
    NSInteger lvl = _statePanel.level > 0 ? _statePanel.level : 3;
    NSArray *rp = [round componentsSeparatedByString:@"-"];
    BOOL pve = rp.count == 2 && ([rp[0] integerValue] == 1 || [rp[1] integerValue] == 7);
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (own && !opp) {
        if (ts >= 0) _myScore = ts + lvl * 1.2;
        if (pve) { _tlMode = @"pve"; _tlTarget = nil; _tlAt = now; }
    } else if (opp && !own) {
        if (ts >= 0) _oppScore[opp] = @(ts + lvl * 1.2);   // cấp họ chưa đọc được → dùng cấp bạn làm mốc
        _tlMode = @"scout"; _tlTarget = opp; _tlAt = now;
    } else if (opp && own) {
        _tlMode = @"fight"; _tlTarget = opp; _tlAt = now;
    }
}

- (NSInteger)rankOf:(NSString *)name {
    for (NSUInteger i = 0; i < _players.count; i++) if ([self name:_players[i][@"name"] matches:name]) return (NSInteger)i + 1;
    return 0;
}

// Điểm sức mạnh ước tính của một đối thủ (đã xem sân thì dùng điểm thật, chưa thì theo máu + hạng).
- (double)strengthOf:(NSString *)name base:(double)base {
    NSNumber *os = _oppScore[name];
    if (os) return os.doubleValue;
    NSInteger oh = -1;
    for (NSDictionary *p in _players) if ([self name:p[@"name"] matches:name]) oh = [p[@"hp"] integerValue];
    NSInteger mh = [self myHP];
    NSInteger orank = [self rankOf:name], mrank = [self myPlace];
    return base + ((oh >= 0 && mh >= 0) ? (oh - mh) / 12.0 : 0) + ((orank && mrank) ? (mrank - orank) * 0.35 : 0);
}

- (double)myStrength {
    NSInteger lvl = _statePanel.level > 0 ? _statePanel.level : 3;
    double my = _myScore > 0 ? _myScore : lvl * 1.2 + 2;
    NSArray *rp = [_statePanel.round componentsSeparatedByString:@"-"];
    NSInteger stage = rp.count == 2 ? [rp[0] integerValue] : 2;
    NSInteger expectLvl = stage <= 1 ? 3 : (stage == 2 ? 4 : (stage == 3 ? 6 : (stage == 4 ? 7 : 8)));
    return my + (lvl - expectLvl) * 0.9 + MAX(-3, MIN(3, _streak)) * 0.4;
}

// Khi chưa thấy sân ai: TL vòng này theo vòng đấu (quái) hoặc trung bình theo các đối thủ có thể gặp.
- (NSString *)expectedWinLine {
    if (![self inMatch]) return nil;
    NSArray *rp = [_statePanel.round componentsSeparatedByString:@"-"];
    if (rp.count != 2) return nil;
    NSInteger st = [rp[0] integerValue], rd = [rp[1] integerValue];
    if (rd == 4 && st >= 2) return nil;   // đi chợ
    double my = [self myStrength];
    if (st == 1 || rd == 7) return [NSString stringWithFormat:TFTL(@"🏆 TL vs quái %.0f%%", @"🏆 WR vs PvE %.0f%%"), MIN(97, 80 + my * 1.5)];
    double base = _myScore > 0 ? _myScore : (_statePanel.level > 0 ? _statePanel.level : 3) * 1.2 + 2;
    NSArray *odds = [self opponentOdds];
    double p = 0;
    if (odds.count) {
        for (NSDictionary *o in odds) p += [o[@"p"] doubleValue] * (100.0 / (1.0 + exp(-(my - [self strengthOf:o[@"name"] base:base]) / 2.5)));
    } else {   // chưa biết ai: so với mặt bằng sảnh (hạng + máu của bạn)
        NSInteger mrank = [self myPlace];
        double lobby = base + (mrank ? (mrank - 4.5) * 0.35 : 0);
        p = 100.0 / (1.0 + exp(-(my - lobby) / 2.5));
    }
    p = MAX(5, MIN(95, p));
    return [NSString stringWithFormat:TFTL(@"🏆 TL ~%.0f%%", @"🏆 WR ~%.0f%%"), p];
}

// TL: khi đang xem sân đối thủ, đang giao tranh, gặp quái; ngoài ra ước tính theo đối thủ có thể gặp.
- (NSString *)matchupLine {
    NSInteger lvl = _statePanel.level > 0 ? _statePanel.level : 3;
    if (!_tlMode || CFAbsoluteTimeGetCurrent() - _tlAt > 25) return [self expectedWinLine];
    double my = _myScore > 0 ? _myScore : lvl * 1.2 + 2;
    // Bổ sung: cấp so với mốc chuẩn của vòng, chuỗi thắng/thua.
    NSArray *rp = [_statePanel.round componentsSeparatedByString:@"-"];
    NSInteger stage = rp.count == 2 ? [rp[0] integerValue] : 2;
    NSInteger expectLvl = stage <= 1 ? 3 : (stage == 2 ? 4 : (stage == 3 ? 6 : (stage == 4 ? 7 : 8)));
    my += (lvl - expectLvl) * 0.9 + MAX(-3, MIN(3, _streak)) * 0.4;
    if ([_tlMode isEqualToString:@"pve"]) {
        double p = MIN(97, 80 + my * 1.5);
        return [NSString stringWithFormat:TFTL(@"🏆 TL vs quái %.0f%%", @"🏆 WR vs PvE %.0f%%"), p];
    }
    if (!_tlTarget) return nil;
    NSNumber *os = _oppScore[_tlTarget];
    double opp;
    if (os) opp = os.doubleValue;
    else {   // chưa xem sân họ: ước tính theo máu và hạng (người đứng trên thường mạnh hơn)
        NSInteger oh = -1;
        for (NSDictionary *p in _players) if ([self name:p[@"name"] matches:_tlTarget]) oh = [p[@"hp"] integerValue];
        NSInteger mh = [self myHP];
        NSInteger orank = [self rankOf:_tlTarget], mrank = [self myPlace];
        double base = _myScore > 0 ? _myScore : lvl * 1.2 + 2;
        opp = base + ((oh >= 0 && mh >= 0) ? (oh - mh) / 12.0 : 0) + ((orank && mrank) ? (mrank - orank) * 0.35 : 0);
    }
    double p = 100.0 / (1.0 + exp(-(my - opp) / 2.5));
    p = MAX(5, MIN(95, p));
    NSInteger rank = [self rankOf:_tlTarget];
    NSString *who = rank ? [NSString stringWithFormat:@"Top %ld", (long)rank] : _tlTarget;
    return [NSString stringWithFormat:TFTL(@"🏆 TL vs %@ %.0f%%%@", @"🏆 WR vs %@ %.0f%%%@"), who, p, os ? @"" : TFTL(@" (ước tính)", @" (est.)")];
}

// Câu AI vô ích (chỉ nhắc tên đội / carry, không có việc cần làm) thì không hiện.
- (BOOL)aiTextIsGeneric:(NSString *)t {
    NSString *f = FoldName(t);
    NSArray *actions = @[@"mua", @"ban", @"roll", @"len", @"giu", @"ghep", @"xep", @"dat", @"lay", @"chon", @"doi", @"buy", @"sell", @"level", @"hold", @"save", @"place", @"pick", @"take", @"slam"];
    BOOL hasAction = NO;
    for (NSString *a in actions) if ([f containsString:a]) { hasAction = YES; break; }
    BOOL restates = [f containsString:@"doidangtheo"] || [f containsString:@"carrychinh"] || [f containsString:@"followingcomp"];
    return restates && !hasAction;
}

// Tỉ lệ thắng của bạn trong ván đang chơi.
- (NSString *)gameWinLine {
    NSInteger n = _gameWins + _gameLosses;
    if (!n) return TFTL(@"🏆 TL —", @"🏆 WR —");
    return [NSString stringWithFormat:TFTL(@"🏆 TL %.0f%%", @"🏆 WR %.0f%%"), 100.0 * _gameWins / n];
}

// "Ván này 3T–2B (60%) · 12 trận: hạng TB 4.1 · Top4 58% · Top1 2"
- (NSString *)statsLine {
    NSMutableArray *f = [NSMutableArray array];
    NSInteger n = _gameWins + _gameLosses;
    if (n > 0) [f addObject:[NSString stringWithFormat:TFTL(@"Ván này %ldT–%ldB (%.0f%% thắng)", @"This game %ldW–%ldL (%.0f%% won)"),
                             (long)_gameWins, (long)_gameLosses, 100.0 * _gameWins / n]];
    NSArray *h = [NSUserDefaults.standardUserDefaults arrayForKey:@"placements"];
    if (h.count) {
        double sum = 0; NSInteger top4 = 0, top1 = 0;
        for (NSNumber *x in h) { sum += x.doubleValue; if (x.integerValue <= 4) top4++; if (x.integerValue == 1) top1++; }
        [f addObject:[NSString stringWithFormat:TFTL(@"%lu trận: hạng TB %.1f · Top4 %.0f%% · Top1 %ld", @"%lu games: avg #%.1f · Top4 %.0f%% · Top1 %ld"),
                      (unsigned long)h.count, sum / h.count, 100.0 * top4 / h.count, (long)top1]];
        [f addObject:[NSString stringWithFormat:TFTL(@"trận trước #%@", @"last #%@"), h.lastObject]];
    }
    return [f componentsJoinedByString:@" · "];
}

- (void)quickStateChanged {
    if (_mode != TFTModePlan) { _mode = TFTModePlan; [self rebuildModeMenu]; }
    _input.text = [_statePanel stateTextWithComp:_selectedComp];
    [NSUserDefaults.standardUserDefaults setObject:_input.text ?: @"" forKey:[self inputKey]];
    _hudLevel = 0;
    [self refreshHUDFromState];
}

- (void)updatePanelUnits {
    NSMutableArray *u = [NSMutableArray arrayWithArray:_selectedComp.units ?: @[]];
    for (NSNumber *L in @[@4, @5, @6, @7, @8, @9]) [u addObjectsFromArray:[_guide boardForLevel:L.integerValue]];
    [_statePanel setUnits:u];
}

- (void)loadGuide {
    if (!_selectedComp) { _guide = nil; [self refreshHUDFromState]; return; }
    TFTMetaComp *comp = _selectedComp;
    _guide = [TFTMetaStore.shared fallbackGuideForComp:comp];
    [self updatePanelUnits];
    [self refreshHUDFromState];
    [TFTMetaStore.shared loadGuideForComp:comp done:^(TFTCompGuide *g) {
        if (self->_selectedComp != comp) return;
        self->_guide = g;
        [self updatePanelUnits];
        [self refreshHUDFromState];
    }];
}

- (NSString *)levelBoardLine {
    if (!_selectedComp || !_guide) return @"";
    NSInteger L = [self effectiveLevel];
    NSMutableArray *n = [NSMutableArray array];
    for (TFTMetaUnit *u in [_guide boardForLevel:L]) [n addObject:u.name];
    NSString *when = _guide.timing[@(L)];
    return [NSString stringWithFormat:@"Đội hình nên ra sân ở cấp %ld: %@.%@", (long)L, [n componentsJoinedByString:@", "],
            when.length ? [NSString stringWithFormat:@" Meta lên cấp %ld ở vòng %@.", (long)L, when] : @""];
}

- (TFTHUDModel *)buildHUDModel {
    TFTHUDModel *m = [TFTHUDModel new];
    NSInteger L = [self effectiveLevel];
    if (_selectedComp) {
        m.title = _selectedComp.name;
        m.tier = _selectedComp.tier;
        m.units = _guide ? [_guide boardForLevel:L] : _selectedComp.units;
        NSString *when = _guide.timing[@(L)];
        m.levelText = when.length ? [NSString stringWithFormat:@"Lv%ld · %@", (long)L, when] : [NSString stringWithFormat:@"Lv%ld", (long)L];
    } else {
        m.title = TFTL(@"Chưa chọn đội — bấm nút ✨", @"No comp yet — tap ✨");
        m.tier = @"";
        m.units = @[];
        m.levelText = [NSString stringWithFormat:@"Lv%ld", (long)L];
    }
    m.alert = U(_lastAdvice.alert_line);
    switch (_lastAdvice.action) {
        case TFT_ECON_ROLL_ALLIN:
        case TFT_ECON_ROLL_SLOW: m.alertColor = [UIColor colorWithRed:1.0 green:0.58 blue:0.32 alpha:1]; break;
        case TFT_ECON_LEVEL: m.alertColor = [UIColor colorWithRed:0.47 green:0.73 blue:1.0 alpha:1]; break;
        default: m.alertColor = [UIColor colorWithRed:0.38 green:0.88 blue:0.56 alpha:1]; break;
    }
    if (_hudAIText.length && [self aiTextIsGeneric:_hudAIText]) _hudAIText = nil;   // AI chỉ nhắc lại tên đội: ẩn
    if (_autoAIRunning) m.decision = TFTL(@"AI: đang nghĩ hướng dẫn cho cấp này…", @"AI: thinking about this level…");
    else if (_hudAIText.length) m.decision = [@"AI: " stringByAppendingString:_hudAIText];
    else if (_lastDecision.length) m.decision = [@"AI: " stringByAppendingString:_lastDecision];
    NSArray *adv = TFTMetaAdvice(_selectedComp, _guide, L, _input.text ?: @"");
    NSMutableArray *shortAdv = [NSMutableArray array];
    for (NSString *a in adv) if (![a hasPrefix:@"ℹ️"] && ![a hasPrefix:@"🎒"]) [shortAdv addObject:a];
    for (NSString *a in adv) if ([a hasPrefix:@"🎒"]) [shortAdv addObject:a];   // gợi ý lắp đồ: xếp sau cùng
    if (!shortAdv.count && adv.count) [shortAdv addObject:adv.lastObject];
    if (_selectedComp && _parsed.valid) {
        NSDictionary *step = TFTNextRoundStep(_selectedComp, _guide, _parsed.stage_major, _parsed.stage_minor);
        if (step) {
            NSString *icon = [step[@"kind"] isEqualToString:@"carousel"] ? @"🎠" : ([step[@"kind"] isEqualToString:@"augment"] ? @"✨" : @"⏭");
            [shortAdv insertObject:[NSString stringWithFormat:@"%@ %@: %@", icon, step[@"round"], step[@"text"]] atIndex:0];
        }
    }
    m.metaLine = [shortAdv componentsJoinedByString:@" · "];
    NSMutableArray *f = [NSMutableArray array];
    if (_predictor.rank_name[0]) [f addObject:[NSString stringWithFormat:@"%@ %d LP", U(_predictor.rank_name), _predictor.lp]];
    if (_parsed.valid) {
        [f addObject:[NSString stringWithFormat:TFTL(@"Vòng %d-%d · %dv · %d máu", @"Stage %d-%d · %dg · %d HP"),
                      _parsed.stage_major, _parsed.stage_minor, _parsed.gold, _parsed.hp]];
        double t4 = tft_predictor_eval_top4(&_predictor, &_parsed);
        if (t4 > 0) [f addObject:[NSString stringWithFormat:TFTL(@"Top4 ~%.0f%%", @"Top 4 ~%.0f%%"), t4 * 100]];
    }
    m.footer = [f componentsJoinedByString:@" · "];
    // Ván thật cho hàng chip; bỏ tên đội để HUD thoáng hơn.
    m.title = @"";
    m.round = _parsed.valid ? [NSString stringWithFormat:@"%d-%d", _parsed.stage_major, _parsed.stage_minor] : _statePanel.round;
    m.gold = _parsed.valid ? _parsed.gold : _statePanel.gold;
    m.level = _parsed.valid && _parsed.level > 0 ? _parsed.level : _statePanel.level;
    m.previewLevel = (_hudLevel > 0 && _hudLevel != m.level) ? _hudLevel : 0;
    m.live = [TFTScreenLink shared].live;
    m.footer = [self matchupLine] ?: @"";
    if (![self inMatch]) {
        NSString *ph = TFTLivePhase();
        m.round = nil; m.gold = -1; m.level = 0; m.previewLevel = 0;
        m.phaseText = ph ? TFTLivePhaseText(ph) : nil;
        m.alertColor = [UIColor colorWithWhite:0.75 alpha:1];
        if ([ph isEqualToString:@"launch"]) {
            m.alert = TFTL(@"Đang vào game…", @"Opening the game…");
            m.alertColor = [UIColor colorWithRed:0.55 green:0.85 blue:1.0 alpha:1];
            m.metaLine = _selectedComp ? @"" : TFTL(@"Chọn đội meta hoặc tự build đội trong app", @"Pick a meta comp or build your own in the app");
        } else if ([ph isEqualToString:@"lobby"]) {
            m.alert = TFTL(@"Đang ở sảnh chờ", @"In the lobby");
            m.metaLine = _selectedComp ? @"" : TFTL(@"Chọn đội meta trong app trước khi tìm trận", @"Pick a meta comp in the app before queuing");
        } else if ([ph isEqualToString:@"queue"]) {
            m.alert = TFTL(@"Đang tìm trận…", @"Finding a match…");
            m.metaLine = TFTL(@"Khi vào trận HUD sẽ tự bắt vòng, vàng, shop", @"Once in game the HUD picks up stage, gold and shop");
        } else if ([ph isEqualToString:@"found"]) {
            m.alert = TFTL(@"Đã tìm thấy trận — bấm Chấp nhận", @"Match found — tap Accept");
            m.alertColor = [UIColor colorWithRed:0.38 green:0.88 blue:0.56 alpha:1];
            m.metaLine = @"";
        } else if ([ph isEqualToString:@"loading"]) {
            m.alert = TFTL(@"Đang vào trận…", @"Loading into the game…");
            m.alertColor = [UIColor colorWithRed:0.55 green:0.85 blue:1.0 alpha:1];
            m.metaLine = _selectedComp ? [NSString stringWithFormat:TFTL(@"Mở đầu: đi chợ lấy %@", @"Opener: grab %@ on carousel"), TFTCarouselItemsLine(_selectedComp, 2)] : @"";
        } else {
            m.alert = TFTL(@"Chưa có thông tin trận", @"No game info yet");
            m.metaLine = TFTL(@"Bật Live rồi vào trận — HUD tự bắt vòng, vàng và bắt đầu hướng dẫn", @"Start Live and join a game — the HUD picks up stage and gold and starts guiding");
        }
        m.decision = @"";
        return m;
    }
    if (_selectedComp && TFTIsCarouselRound(m.round)) {
        m.alert = [NSString stringWithFormat:TFTL(@"🎠 Đi chợ: %@", @"🎠 Carousel: %@"), TFTCarouselItemsLine(_selectedComp, 3)];
        m.alertColor = [UIColor colorWithRed:1.0 green:0.72 blue:0.38 alpha:1];
        NSString *u = TFTCarouselUnitsLine(_selectedComp);
        if (u.length) [shortAdv insertObject:[NSString stringWithFormat:TFTL(@"🎯 Tướng nên bắt: %@", @"🎯 Grab: %@"), u] atIndex:0];
    }
    if (_augOffer.count && CFAbsoluteTimeGetCurrent() - _augOfferAt < 15) {
        NSDictionary *best = _augOffer.firstObject;
        m.alert = [NSString stringWithFormat:TFTL(@"✨ Chọn lõi: %@%@", @"✨ Pick: %@%@"), best[@"name"],
                   [best[@"why"] length] ? [NSString stringWithFormat:@" (%@)", best[@"why"]] : @""];
        m.alertColor = [UIColor colorWithRed:0.78 green:0.62 blue:1.0 alpha:1];
        NSMutableArray *rest = [NSMutableArray array];
        for (NSUInteger i = 1; i < _augOffer.count; i++) [rest addObject:_augOffer[i][@"name"]];
        if (rest.count) [shortAdv insertObject:[NSString stringWithFormat:TFTL(@"Sau đó: %@", @"Then: %@"), [rest componentsJoinedByString:@" › "]] atIndex:0];
    }
    if (_itemOffer.count && CFAbsoluteTimeGetCurrent() - _itemOfferAt < 20) {
        NSDictionary *best = _itemOffer.firstObject;
        m.alert = [NSString stringWithFormat:TFTL(@"🛡 Chọn trang bị: %@%@", @"🛡 Pick item: %@%@"), best[@"name"],
                   [best[@"why"] length] ? [NSString stringWithFormat:@" (%@)", best[@"why"]] : @""];
        m.alertColor = [UIColor colorWithRed:0.98 green:0.72 blue:0.38 alpha:1];
        NSMutableArray *rest = [NSMutableArray array];
        for (NSUInteger i = 1; i < _itemOffer.count; i++) [rest addObject:_itemOffer[i][@"name"]];
        if (rest.count) [shortAdv insertObject:[NSString stringWithFormat:TFTL(@"Sau đó: %@", @"Then: %@"), [rest componentsJoinedByString:@" › "]] atIndex:0];
    }
    m.place = [self myPlace];
    m.alive = _players.count;
    m.hp = [self myHP];
    NSString *opp = [self nextOpponentLine];
    if (opp) m.footer = m.footer.length ? [NSString stringWithFormat:@"%@ · ⚔ %@", m.footer, opp] : [@"⚔ " stringByAppendingString:opp];
    // ===== Sắp xếp gợi ý theo ưu tiên, tối đa 3 dòng =====
    NSString *shopLine = [self shopAdviceLine];
    BOOL itemEvt = _itemOffer.count && CFAbsoluteTimeGetCurrent() - _itemOfferAt < 20;
    BOOL augEvt = !itemEvt && _augOffer.count && CFAbsoluteTimeGetCurrent() - _augOfferAt < 15;
    BOOL carouselEvt = _selectedComp && TFTIsCarouselRound(m.round);
    NSString *stepLine = nil, *thenLine = nil, *grabLine = nil;
    NSMutableArray *advLines = [NSMutableArray array];
    for (NSString *a in shortAdv) {
        if ([a hasPrefix:@"🎠"] || [a hasPrefix:@"✨"] || [a hasPrefix:@"⏭"]) { if (!stepLine) stepLine = a; }
        else if ([a hasPrefix:TFTL(@"Sau đó", @"Then")]) { if (!thenLine) thenLine = a; }
        else if ([a hasPrefix:@"🎯"]) { if (!grabLine) grabLine = a; }
        else if (![a hasPrefix:@"🎒"]) [advLines addObject:a];
    }
    NSMutableArray *lines = [NSMutableArray array];
    // 1) việc gấp: chọn trang bị / chọn lõi / đi chợ / shop đang mở
    if ((itemEvt || augEvt) && thenLine) [lines addObject:thenLine];
    if (carouselEvt && grabLine) [lines addObject:grabLine];
    if (shopLine && !itemEvt && !augEvt) [lines addObject:shopLine];
    // 2) lên cấp, ghép đồ, xếp đội
    NSString *lvl = [self levelUpLine:m.level round:m.round gold:m.gold];
    if (lvl && !itemEvt && !augEvt) [lines addObject:lvl];
    NSString *bl = [self benchLine];
    if (bl) [lines addObject:bl];
    NSString *pos = [self positioningLine:m.level];
    if (pos && !shopLine && !itemEvt && !augEvt) [lines addObject:pos];
    // 3) khi còn chỗ: mở khoá tướng, mốc vòng sau, gợi ý mua bán khác
    for (TFTMetaUnit *u in ([_guide boardForLevel:m.level > 0 ? m.level : 8] ?: _selectedComp.units)) {
        if (!u.unlock.length) continue;
        [lines addObject:[NSString stringWithFormat:TFTL(@"🔓 Mở khoá %@: %@", @"🔓 Unlock %@: %@"), u.name, u.unlock]];
        break;
    }
    if (stepLine && !augEvt && !itemEvt) [lines addObject:stepLine];
    if (!shopLine) [lines addObjectsFromArray:advLines];
    if (lines.count > 3) [lines removeObjectsInRange:NSMakeRange(3, lines.count - 3)];
    if (!_selectedComp) m.alert = TFTL(@"Chưa chọn đội — mở app chọn đội meta", @"No comp yet — open the app to pick one");
    m.metaLine = [lines componentsJoinedByString:@"\n"];
    // Dòng cuối gọn: chuỗi · vàng cuối vòng · TL · đối thủ
    NSMutableArray *foot = [NSMutableArray array];
    NSString *inc = [self incomeShort];
    if (inc) [foot addObject:inc];
    if (m.footer.length) [foot addObject:m.footer];
    m.footer = [foot componentsJoinedByString:@" · "];

    // Giữ ổn định: chỉ đổi lời khuyên khi tình huống đổi (vòng, cấp, mốc 10 vàng, shop, lõi, hạng, câu AI).
    NSString *key = [NSString stringWithFormat:@"%@|%ld|%ld|%ld|%ld|%@|%d|%ld|%@|%lu|%@",
                     m.round, (long)m.level, (long)(m.gold / 10), (long)_streak, (long)_lastIncome, [[[_liveShop componentsJoinedByString:@","] stringByAppendingString:[self matchupLine] ?: @""] stringByAppendingString:_benchCand ?: @""],
                     (_augOffer.count && CFAbsoluteTimeGetCurrent() - _augOfferAt < 15) + 2 * (_itemOffer.count && CFAbsoluteTimeGetCurrent() - _itemOfferAt < 20), (long)m.place,
                     _selectedComp.compId, (unsigned long)m.decision.hash, _autoAIRunning ? @"ai" : @""];
    if ([key isEqualToString:_hudKey] && _hudCache) {
        m.alert = _hudCache[@"a"]; m.alertColor = _hudCache[@"c"]; m.metaLine = _hudCache[@"m"]; m.footer = _hudCache[@"f"];
    } else {
        _hudKey = key;
        _hudCache = @{@"a": m.alert ?: @"", @"c": m.alertColor ?: UIColor.whiteColor, @"m": m.metaLine ?: @"", @"f": m.footer ?: @""};
    }
    return m;
}

static NSInteger RoundValue(NSString *r) {
    NSArray *p = [r componentsSeparatedByString:@"-"];
    return p.count == 2 ? [p[0] integerValue] * 10 + [p[1] integerValue] : 0;
}

// Nên lên cấp không: so cấp hiện tại với mốc lên cấp của đội (hoặc mốc chuẩn), tính XP và vàng cần.
- (NSString *)levelUpLine:(NSInteger)level round:(NSString *)round gold:(NSInteger)gold {
    if (level <= 0 || !round.length || level >= 10) return nil;
    NSDictionary *std = @{@4: @"2-1", @5: @"2-5", @6: @"3-2", @7: @"4-1", @8: @"4-2", @9: @"5-2", @10: @"6-1"};
    NSMutableDictionary *timing = [std mutableCopy];
    for (NSNumber *L in _guide.timing) if ([_guide.timing[L] length]) timing[L] = _guide.timing[L];
    NSInteger now = RoundValue(round), target = level;
    for (NSInteger L = level + 1; L <= 10; L++) { NSString *t = timing[@(L)]; if (t && RoundValue(t) <= now) target = L; }
    NSInteger next = level + 1;
    NSString *nextAt = timing[@(next)];
    NSInteger rem = _xpNeed > 0 ? MAX(0, _xpNeed - _xpCur) : -1;
    NSInteger buys = rem >= 0 ? (rem + 3) / 4 : -1, cost = buys * 4;
    BOOL rollLevel = _guide.rollLevel && level == _guide.rollLevel;
    if (target > level) {
        if (rem >= 0 && gold >= cost) return [NSString stringWithFormat:TFTL(@"⬆️ Lên Lv%ld ngay: mua XP %ld lần (%ld vàng)", @"⬆️ Level to %ld now: buy XP %ld× (%ld gold)"), (long)next, (long)buys, (long)cost];
        if (rem >= 0) return [NSString stringWithFormat:TFTL(@"⬆️ Cần lên Lv%ld (thiếu %ld XP = %ld vàng)", @"⬆️ Need Lv%ld (%ld XP = %ld gold short)"), (long)next, (long)rem, (long)cost];
        return [NSString stringWithFormat:TFTL(@"⬆️ Đã tới mốc lên Lv%ld", @"⬆️ Time to hit Lv%ld"), (long)next];
    }
    if (rollLevel) return [NSString stringWithFormat:TFTL(@"🎯 Lv%ld là cấp roll của đội: giữ cấp, roll tìm 2 sao", @"🎯 Lv%ld is the roll level: hold and roll for 2★"), (long)level];
    if (nextAt) return [NSString stringWithFormat:TFTL(@"⏱ Giữ Lv%ld · lên Lv%ld ở vòng %@%@", @"⏱ Stay Lv%ld · Lv%ld at %@%@"), (long)level, (long)next, nextAt,
                        rem >= 0 ? [NSString stringWithFormat:TFTL(@" (còn %ld XP)", @" (%ld XP left)"), (long)rem] : @""];
    return nil;
}

// Gợi ý xếp đội: ai đứng hàng đầu, ai hàng sau (theo đội ở cấp hiện tại).
- (NSString *)positioningLine:(NSInteger)level {
    NSArray<TFTMetaUnit *> *board = level > 0 ? [_guide boardForLevel:level] : nil;
    if (!board.count) board = _selectedComp.units;
    if (!board.count) return nil;
    NSMutableArray *front = [NSMutableArray array], *back = [NSMutableArray array];
    for (TFTMetaUnit *u in board) {
        if (u.pos >= 0 && u.pos <= 13) [front addObject:u.name];
        else if (u.pos >= 14) [back addObject:u.name];
    }
    if (!front.count && !back.count) return nil;
    NSMutableArray *p = [NSMutableArray array];
    if (front.count) [p addObject:[NSString stringWithFormat:TFTL(@"trước: %@", @"front: %@"), [front componentsJoinedByString:@", "]]];
    if (back.count) [p addObject:[NSString stringWithFormat:TFTL(@"sau: %@", @"back: %@"), [back componentsJoinedByString:@", "]]];
    return [NSString stringWithFormat:TFTL(@"📌 Xếp %@", @"📌 Position %@"), [p componentsJoinedByString:@" · "]];
}

// Màn hình đang hiển thị trên cùng (kể cả khi tab này chưa mở).
- (UIViewController *)topController {
    UIWindow *win = self.view.window;
    if (!win) {
        for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
            if (![sc isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *w in ((UIWindowScene *)sc).windows) if (w.isKeyWindow) win = w;
        }
    }
    UIViewController *top = win.rootViewController ?: self;
    while (top.presentedViewController) top = top.presentedViewController;
    return top;
}

- (void)openCoach {
    if ([self topController] != self.view.window.rootViewController && self.view.window) return;
    UIViewController *root;
    if (_selectedComp) {
        root = [[TFTCompDetailViewController alloc] initWithComp:_selectedComp fontSize:_fontSize level:[self effectiveLevel]];
    } else {
        [self openCompPicker];
        return;
    }
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:root];
    [[self topController] presentViewController:nav animated:YES completion:nil];
}

- (void)runLevelAI:(NSString *)prompt update:(void (^)(NSString *, BOOL))update {
    if (!TFTBrandOK()) { update(TFTL(@"Bản TFT Coach bị sửa đổi. Hãy tải bản gốc để dùng AI.", @"This TFT Coach build was modified. Install the original to use AI."), YES); return; }
    if ([TFTCloudAI active]) {
        if (_cloudBusy) { update(TFTL(@"AI đang bận, thử lại sau vài giây.", @"AI is busy, try again in a few seconds."), YES); return; }
        _cloudBusy = YES;
        NSString *sys = [(TFTIsEnglish() ? kSystemKnowledgeEN : kSystemKnowledge) stringByAppendingString:
                         TFTL(@"\nBạn đang xem dữ liệu đọc tự động từ màn hình ván Đấu Trường Chân Lý. Trả lời tiếng Việt, cực ngắn, chỉ việc cần làm ngay; không nhắc lại tên đội hình; không dùng markdown.",
                              @"\nYou get game data read automatically from a live TFT screen. Be very short, only what to do now; don't repeat the comp name; no markdown.")];
        NSString *p = [prompt stringByReplacingOccurrencesOfString:@" /no_think" withString:@""];
        if (TFTGlobalStateText.length && ![p containsString:TFTGlobalStateText]) p = [p stringByAppendingFormat:TFTL(@"\nTrạng thái ván đọc từ màn hình: %@", @"\nGame state read from screen: %@"), TFTGlobalStateText];
        __weak typeof(self) weakSelf = self;
        [TFTCloudAI generateSystem:sys prompt:p completion:^(NSString *text, NSString *error) {
            typeof(self) me = weakSelf;
            if (!me) return;
            me->_cloudBusy = NO;
            NSString *a = StripThink(text ?: @"");
            if (a.length) {
                me->_hudAIText = [me shortAI:a];
                me->_hudPreview.model = [me buildHUDModel];
                [me->_pip refreshFrame];
            }
            update(a.length ? a : [TFTL(@"Lỗi AI: ", @"AI error: ") stringByAppendingString:error ?: @"?"], YES);
        }];
        return;
    }
    if (!_engine || _busy) {
        update(_engine ? TFTL(@"AI đang bận, thử lại sau vài giây.", @"AI is busy, try again in a few seconds.")
                       : TFTL(@"Model chưa sẵn sàng. Vào tab “HUD & AI” để tải model.", @"Model not ready. Open the “HUD & AI” tab to load it."), YES);
        return;
    }
    _busy = YES;
    [self updateAskButton];
    TFTGenJob *job = [TFTGenJob new];
    job.raw = [NSMutableString string];
    job.update = update;
    NSString *sys = TFTIsEnglish() ? kSystemKnowledgeEN : kSystemKnowledge;
    tft_engine *engine = _engine;
    BOOL background = UIApplication.sharedApplication.applicationState != UIApplicationStateActive;
    BOOL needCPU = background && gUsingGPU;
    NSString *modelPath = needCPU ? [self findModelPath] : nil;
    int maxTokens = background ? 160 : 380;
    job.gpu = gUsingGPU && !needCPU;
    _currentJob = job;
    CFTypeRef ctx = CFBridgingRetain(job);
    dispatch_async(_queue, ^{
        char err[256] = {0};
        double tps = 0;
        tft_engine *eng = engine;
        if (needCPU) {
            if (!gEngineCPU && modelPath) gEngineCPU = tft_engine_load(modelPath.fileSystemRepresentation, 0, 1536, err, sizeof err);
            eng = gEngineCPU;
            tft_engine_set_threads(eng, 2);   // chạy nền khi đang chơi: 2 luồng để game không giật
        }
        int n = eng ? tft_engine_generate(eng, sys.UTF8String, prompt.UTF8String, maxTokens, 0.3f, OnJobPiece, (void *)ctx, &tps, err, sizeof err) : -1;
        NSString *errMsg = U(err);
        TFTGenJob *j = CFBridgingRelease(ctx);
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_busy = NO;
            [self updateAskButton];
            NSString *a = StripThink(j.raw);
            if (n < 0) a = [TFTL(@"Lỗi: ", @"Error: ") stringByAppendingString:errMsg];
            if (n >= 0 && a.length) {
                self->_hudAIText = [self shortAI:a];
                self->_hudPreview.model = [self buildHUDModel];
                [self->_pip refreshFrame];
            }
            j.update(a.length ? a : TFTL(@"(AI không trả lời, thử lại.)", @"(No answer, try again.)"), YES);
        });
    });
}

#pragma mark Auto AI

// Rút gọn câu trả lời của AI thành 1–2 câu cho HUD.
- (NSString *)shortAI:(NSString *)text {
    NSString *t = [[text stringByReplacingOccurrencesOfString:@"\n" withString:@" "] stringByReplacingOccurrencesOfString:@"*" withString:@""];
    t = [t stringByReplacingOccurrencesOfString:@"#" withString:@""];
    while ([t containsString:@"  "]) t = [t stringByReplacingOccurrencesOfString:@"  " withString:@" "];
    t = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSMutableString *out = [NSMutableString string];
    __block NSInteger sentences = 0;
    [t enumerateSubstringsInRange:NSMakeRange(0, t.length) options:NSStringEnumerationBySentences usingBlock:^(NSString *sub, NSRange r, NSRange er, BOOL *stop) {
        [out appendString:sub];
        if (++sentences >= 2 || out.length > 110) *stop = YES;
    }];
    NSString *res = out.length ? out : t;
    if (res.length > 160) res = [[res substringToIndex:157] stringByAppendingString:@"…"];
    return [res stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

- (void)aiModeChanged {
    _autoAI = (_aiSeg.selectedSegmentIndex == 0);
    [NSUserDefaults.standardUserDefaults setBool:_autoAI forKey:@"autoAI"];
    _lastAIKey = nil;
    [self applyAIMode];
    if (_autoAI) {
        [self flashStatus:TFTL(@"AI sẽ tự hướng dẫn mỗi khi bạn đổi cấp, đổi đội hoặc sửa ván.", @"AI will guide you whenever you change level, comp or game state.")];
        [self scheduleAutoAI];
    } else {
        [_autoAITimer invalidate];
    }
}

// Ẩn/hiện các phần theo chế độ để màn hình gọn.
- (void)applyAIMode {
    _autoAI = YES;
    BOOL autoMode = YES;
    [UIView animateWithDuration:0.3 animations:^{
        self->_autoBox.alpha = autoMode ? 1 : 0;
        self->_manualResult.alpha = autoMode ? 0 : 1;
        self->_modeButton.alpha = autoMode ? 0 : 1;
        self->_askButton.alpha = autoMode ? 0 : 1;
    }];
    // Bỏ phần Hỏi AI / Chép: AI chạy tự động, câu trả lời hiện thẳng trên HUD.
    _autoBox.hidden = YES;
    _modeButton.hidden = YES;
    _askButton.hidden = YES;
    _manualResult.hidden = YES;
    _speedLabel.hidden = YES;
    _inputHeight.constant = autoMode ? 120 : 200;
    _inputLabel.hidden = YES;
    _input.hidden = YES;
    _inputLabel.text = autoMode ? TFTL(@"Ván hiện tại (tuỳ chọn — giúp AI và gợi ý mua/bán chính xác hơn):", @"Current game (optional — makes AI and buy/sell tips more accurate):")
                                : TFTL(@"Trạng thái ván (sửa theo ván của bạn):", @"Game state (edit to match your game):");
    [self updateAutoBox];
}

- (void)updateAutoBox {
    NSString *comp = _selectedComp.name ?: TFTL(@"chưa chọn đội", @"no comp selected");
    _autoInfo.text = [NSString stringWithFormat:TFTL(@"AI tự hỏi theo: %@ · Lv%ld. Tự chạy lại 3 giây sau mỗi lần bạn đổi cấp, đổi đội hoặc sửa ván.",
                                                    @"AI asks about: %@ · Lv%ld. Re-runs 3 seconds after you change level, comp or game state."),
                      comp, (long)[self effectiveLevel]];
    if (![self inMatch]) {
        _autoInfo.text = TFTL(@"AI chỉ hướng dẫn khi đang trong trận (bật Live ở mục Ván của bạn).", @"AI only guides during a game (start Live in Your game).");
        _autoAnswer.text = TFTL(@"Chưa có thông tin trận. Bật Live rồi vào trận, AI sẽ tự bắt vòng, vàng, cấp và bắt đầu hướng dẫn.",
                                @"No game info yet. Start Live and join a game; AI will pick up stage, gold, level and start guiding.");
        return;
    }
    if (_autoAIRunning) _autoAnswer.text = TFTL(@"Đang nghĩ…", @"Thinking…");
    else if (_autoFullAnswer.length) _autoAnswer.text = _autoFullAnswer;
    else if (!_engine) _autoAnswer.text = TFTL(@"Đang chờ model AI sẵn sàng…", @"Waiting for the AI model…");
    else if (!_selectedComp) _autoAnswer.text = TFTL(@"Chọn một đội hình (nút ✨ hoặc tab Đội hình) để AI bắt đầu hướng dẫn.", @"Pick a comp (✨ button or Comps tab) so AI can start guiding.");
    else _autoAnswer.text = TFTL(@"AI sẽ trả lời ở đây.", @"AI answers will appear here.");
}

- (void)askAutoNow {
    _lastAIKey = nil;
    [_autoAITimer invalidate];
    [self runAutoAI];
}

- (void)copyAutoAnswer {
    UIPasteboard.generalPasteboard.string = _autoAnswer.text ?: @"";
    [self flashStatus:TFTL(@"Đã chép câu trả lời.", @"Answer copied.")];
}

- (void)toggleThink {
    BOOL show = _think.hidden;
    _think.hidden = !show;
    _thinkTitle.hidden = !show;
    UIButtonConfiguration *c = _thinkButton.configuration;
    c.title = show ? TFTL(@"Ẩn suy nghĩ", @"Hide reasoning") : TFTL(@"Xem AI suy nghĩ", @"Show reasoning");
    _thinkButton.configuration = c;
    [self applyFontToButton:_thinkButton bold:NO];
}

- (NSString *)autoAIKey {
    if ([TFTScreenLink shared].live) {
        // Đang Live: vàng đổi liên tục, nên chỉ hỏi lại AI khi sang vòng mới, đổi cấp hoặc đổi tướng.
        NSArray *lines = [(_input.text ?: @"") componentsSeparatedByString:@"\n"];
        NSString *rest = lines.count > 1 ? [[lines subarrayWithRange:NSMakeRange(1, lines.count - 1)] componentsJoinedByString:@"\n"] : @"";
        return [NSString stringWithFormat:@"live|%@|%ld|%@|%lu|%@", _selectedComp.compId ?: @"-", (long)[self effectiveLevel],
                _statePanel.round, (unsigned long)rest.hash, TFTLangCode()];
    }
    return [NSString stringWithFormat:@"%@|%ld|%lu|%@", _selectedComp.compId ?: @"-", (long)[self effectiveLevel],
            (unsigned long)(_input.text ?: @"").hash, TFTLangCode()];
}

// Chờ 3 giây sau thay đổi cuối rồi mới chạy (đỡ tốn pin khi đang gõ).
- (void)scheduleAutoAI {
    if (!_autoAI || !_selectedComp || ![self aiReady] || ![self inMatch]) return;
    NSString *key = [self autoAIKey];
    if ([key isEqualToString:_lastAIKey]) return;
    [_autoAITimer invalidate];
    __weak typeof(self) weakSelf = self;
    _autoAITimer = [NSTimer scheduledTimerWithTimeInterval:3.0 repeats:NO block:^(NSTimer *t) {
        (void)t;
        [weakSelf runAutoAI];
    }];
}

- (void)runAutoAI {
    if (!_autoAI || !_selectedComp || ![self aiReady]) return;
    if (![self inMatch]) { [self updateAutoBox]; return; }   // chưa vào trận: không hướng dẫn
    // Khi ở nền chỉ chạy lúc đang Live (AI chuyển sang CPU); không Live thì đợi quay lại app.
    BOOL active = UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
    if ((!active && ![TFTScreenLink shared].live) || _busy || _cloudBusy) {
        __weak typeof(self) weakSelf = self;
        _autoAITimer = [NSTimer scheduledTimerWithTimeInterval:4.0 repeats:NO block:^(NSTimer *t) { (void)t; [weakSelf runAutoAI]; }];
        return;
    }
    NSString *key = [self autoAIKey];
    if ([key isEqualToString:_lastAIKey]) return;
    _lastAIKey = key;
    TFTCompGuide *guide = _guide ?: [TFTMetaStore.shared fallbackGuideForComp:_selectedComp];
    NSString *basePrompt = TFTLevelPrompt(_selectedComp, guide, [self effectiveLevel]);
    if (TFTIsCarouselRound(_statePanel.round)) {
        basePrompt = [NSString stringWithFormat:TFTL(@"Đang ở vòng đi chợ %@. Đội meta: %@. Đồ thành phần cần theo thứ tự: %@. Tướng chủ lực: %@. Ván hiện tại: %@\nNên chọn đồ nào trên băng chuyền, ưu tiên tướng nào cầm đồ đó?",
                                                     @"Carousel round %@. Meta comp: %@. Components needed in order: %@. Carries: %@. Current game: %@\nWhich item should I take on the carousel, and which champion holding it?"),
                      _statePanel.round, _selectedComp.name, TFTCarouselItemsLine(_selectedComp, 4), TFTCarouselUnitsLine(_selectedComp), TFTGlobalStateText ?: @""];
    }
    NSString *prompt = [basePrompt stringByAppendingString:
                        TFTL(@"\nTrả lời tối đa 2 câu ngắn, đi thẳng vào việc cần làm ngay. /no_think",
                             @"\nAnswer in at most 2 short sentences, only what to do right now. /no_think")];
    _autoAIRunning = YES;
    _hudPreview.model = [self buildHUDModel];
    [self updateAutoBox];
    [self runLevelAI:prompt update:^(NSString *text, BOOL done) {
        if (!done) { self->_autoAnswer.text = text; return; }
        self->_autoAIRunning = NO;
        if (text.length) self->_autoFullAnswer = text;
        [self updateAutoBox];
        self->_hudPreview.model = [self buildHUDModel];
        [self->_pip refreshFrame];
    }];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self attachBubbleToWindow:self.view.window];
}

- (void)attachBubbleToWindow:(UIWindow *)w {
    // Đã bỏ nút nổi tròn (mở trang meta + hỏi AI): trùng với tab Meta và HUD.
    (void)w;
    [_bubble removeFromSuperview];
    _bubble = nil;
}

- (void)updatePiPButton:(BOOL)active {
    UIButtonConfiguration *c = _pipButton.configuration;
    c.title = active ? TFTL(@"Tắt HUD nổi", @"Close HUD") : TFTL(@"HUD nổi", @"Floating HUD");
    c.image = TFTBadgeIcon(active ? @"rectangle.on.rectangle.slash" : @"rectangle.on.rectangle", AccentForIcon(@"rectangle.on.rectangle"), 36);
    _pipButton.configuration = c;
    [self applyFontToButton:_pipButton bold:NO];
    if (active) [self flashStatus:TFTL(@"Đã bật HUD nổi — giờ chuyển sang game TFT, khung nổi sẽ đi theo.", @"Floating HUD on — switch to TFT, it will stay on top.")];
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
        [self flashStatus:TFTL(@"Đang bật HUD nổi…", @"Starting floating HUD…")];
    } else {
        [self flashStatus:err.localizedDescription ?: TFTL(@"Không bật được PiP trên máy này.", @"PiP can't start on this device.")];
    }
}

- (void)recordRoundWon {
    _parsed = tft_parse_state_text(_input.text.UTF8String ?: "");
    tft_predictor_record_round(&_predictor, &_parsed, true);
    [self savePredictorState];
    [self refreshHUDFromState];
    [self flashStatus:TFTL(@"Đã ghi: thắng vòng (đã cập nhật Model dự đoán).", @"Logged: round won (predictor updated).")];
}

- (void)recordRoundLost {
    _parsed = tft_parse_state_text(_input.text.UTF8String ?: "");
    tft_predictor_record_round(&_predictor, &_parsed, false);
    [self savePredictorState];
    [self refreshHUDFromState];
    [self flashStatus:TFTL(@"Đã ghi: thua vòng (đã cập nhật Model dự đoán).", @"Logged: round lost (predictor updated).")];
}

- (void)recordMatchTapped {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:TFTL(@"Ghi kết quả trận", @"Log game result")
                                                              message:TFTL(@"Nhập hạng (1–8) và thay đổi LP (vd: +21 hoặc -13) để Model học Top 4.", @"Enter placement (1–8) and LP change (e.g. +21 or -13) so the model learns top 4.")
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = TFTL(@"Hạng (1 - 8)", @"Placement (1 - 8)");
        tf.keyboardType = UIKeyboardTypeNumberPad;
    }];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = TFTL(@"LP (+/- vd: 21 hoặc -13)", @"LP (+/- e.g. 21 or -13)");
        tf.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:TFTL(@"Lưu trận", @"Save game") style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
        (void)act;
        int place = [ac.textFields[0].text intValue];
        int delta = [ac.textFields[1].text intValue];
        if (place < 1 || place > 8) {
            [self flashStatus:TFTL(@"Hạng phải từ 1 đến 8.", @"Placement must be 1 to 8.")];
            return;
        }
        self->_parsed = tft_parse_state_text(self->_input.text.UTF8String ?: "");
        tft_predictor_record_match(&self->_predictor, &self->_parsed, place, delta);
        [self savePredictorState];
        NSMutableArray *h = [[NSUserDefaults.standardUserDefaults arrayForKey:@"placements"] mutableCopy] ?: [NSMutableArray array];
        [h addObject:@(place)];
        while (h.count > 100) [h removeObjectAtIndex:0];
        [NSUserDefaults.standardUserDefaults setObject:h forKey:@"placements"];
        [self refreshHUDFromState];
        [self flashStatus:[NSString stringWithFormat:TFTL(@"Đã lưu #%d (%+d LP) · Model #%d.", @"Saved #%d (%+d LP) · Model #%d."), place, delta, self->_predictor.model_version]];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:TFTL(@"Đặt Rank / LP", @"Set rank / LP") style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
        (void)act;
        [self editRankTapped];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:TFTL(@"Huỷ", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)editRankTapped {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:TFTL(@"Cập nhật Rank & LP", @"Update rank & LP")
                                                              message:nil
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = TFTL(@"Rank (vd: Bronze I)", @"Rank (e.g. Bronze I)");
        tf.text = [NSString stringWithUTF8String:self->_predictor.rank_name];
    }];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = TFTL(@"LP hiện tại (vd: 62)", @"Current LP (e.g. 62)");
        tf.text = [NSString stringWithFormat:@"%d", self->_predictor.lp];
        tf.keyboardType = UIKeyboardTypeNumberPad;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:TFTL(@"Lưu", @"Save") style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
        (void)act;
        NSString *r = [ac.textFields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        int lp = [ac.textFields[1].text intValue];
        tft_predictor_set_rank(&self->_predictor, r.UTF8String, lp);
        [self savePredictorState];
        [self refreshHUDFromState];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:TFTL(@"Huỷ", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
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
        message:TFTL(@"Model TFT-Qwen3-0.6B (TFT Set 19, patch 19.1) chạy hoàn toàn trên iPhone, không cần mạng.\n\n• Bấm “HUD nổi (PiP)” để ghim bảng tóm tắt nổi khi chuyển sang TFT.\n• Dùng “Thắng / Thua / Ghi trận” để huấn luyện model online dự đoán Top 4 & thắng vòng và theo dõi LP.\n\nMã nguồn và model: github.com/iOSVNNews/TFTCoach (model TFT-Qwen3-0.6B, Apache-2.0). Dự án không chính thức, không liên quan Riot Games.", @"The TFT-Qwen3-0.6B model (TFT Set 19, patch 19.1) runs fully on your iPhone, no network needed.\n\n• Tap “Floating HUD” to pin a summary over TFT (Picture in Picture).\n• Use “Won / Lost / Log game” to train the top-4 predictor and track LP.\n\nSource and model: github.com/iOSVNNews/TFTCoach (TFT-Qwen3-0.6B model, Apache-2.0). Unofficial project, not affiliated with Riot Games.")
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
    TFTIsEnglish();
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [self buildUI];
    [self.window makeKeyAndVisible];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(buildUI) name:TFTLanguageChangedNotification object:nil];
    return YES;
}

// Icon thanh dưới vẽ riêng (không dùng icon hệ thống): 0 Meta · 1 HUD & AI · 2 Build.
static UIImage *TFTTabIcon(NSInteger kind) {
    CGFloat S = 28;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(S, S)];
    UIImage *img = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        (void)ctx;
        [UIColor.blackColor setStroke];
        [UIColor.blackColor setFill];
        UIBezierPath *(^hex)(CGPoint, CGFloat) = ^UIBezierPath *(CGPoint c, CGFloat R) {
            UIBezierPath *p = [UIBezierPath bezierPath];
            for (int k = 0; k < 6; k++) {
                CGFloat a = (CGFloat)(-M_PI_2 + k * M_PI / 3);
                CGPoint q = CGPointMake(c.x + R * cos(a), c.y + R * sin(a));
                if (k == 0) [p moveToPoint:q]; else [p addLineToPoint:q];
            }
            [p closePath];
            p.lineJoinStyle = kCGLineJoinRound;
            return p;
        };
        UIBezierPath *(^spark)(CGPoint, CGFloat) = ^UIBezierPath *(CGPoint c, CGFloat R) {
            UIBezierPath *p = [UIBezierPath bezierPath];
            for (int k = 0; k < 8; k++) {
                CGFloat a = (CGFloat)(-M_PI_2 + k * M_PI / 4);
                CGFloat rr = (k % 2 == 0) ? R : R * 0.3;
                CGPoint q = CGPointMake(c.x + rr * cos(a), c.y + rr * sin(a));
                if (k == 0) [p moveToPoint:q]; else [p addLineToPoint:q];
            }
            [p closePath];
            return p;
        };
        if (kind == 0) {   // Meta: khiên lục giác + ngôi sao (như icon app)
            UIBezierPath *h = hex(CGPointMake(S / 2, S / 2), S * 0.44);
            h.lineWidth = 2.4; [h stroke];
            [spark(CGPointMake(S / 2, S / 2), S * 0.26) fill];
        } else if (kind == 1) {   // HUD & AI: khung HUD + tia sáng AI
            UIBezierPath *box = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(2.5, 6, S - 9, S - 12) cornerRadius:4.5];
            box.lineWidth = 2.4; [box stroke];
            UIBezierPath *l1 = [UIBezierPath bezierPath]; [l1 moveToPoint:CGPointMake(7, 13)]; [l1 addLineToPoint:CGPointMake(14, 13)];
            [l1 moveToPoint:CGPointMake(7, 17.5)]; [l1 addLineToPoint:CGPointMake(12, 17.5)];
            l1.lineWidth = 2.2; l1.lineCapStyle = kCGLineCapRound; [l1 stroke];
            [[UIColor clearColor] setFill];
            CGContextSetBlendMode(ctx.CGContext, kCGBlendModeClear);
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(S - 14, 0, 14, 14)] fill];
            CGContextSetBlendMode(ctx.CGContext, kCGBlendModeNormal);
            [UIColor.blackColor setFill];
            [spark(CGPointMake(S - 7, 7), 7) fill];
        } else {   // Build: cụm 3 ô lục giác (bàn cờ)
            CGFloat R = S * 0.21;
            UIBezierPath *a = hex(CGPointMake(S * 0.3, S * 0.36), R), *b = hex(CGPointMake(S * 0.7, S * 0.36), R);
            a.lineWidth = b.lineWidth = 2.2; [a stroke]; [b stroke];
            [hex(CGPointMake(S * 0.5, S * 0.7), R) fill];
        }
    }];
    return [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

// Tab 1: đội hình meta (như lolchess.gg). Tab 2: HUD, kinh tế, hỏi AI.
- (void)buildUI {
    for (UIView *v in self.window.subviews.copy) if ([v isKindOfClass:[TFTFloatingBubble class]]) [v removeFromSuperview];
    CGFloat fs = 17.0;
    TFTCompListViewController *list = [[TFTCompListViewController alloc] initBrowseWithFontSize:fs];
    UINavigationController *n1 = [[UINavigationController alloc] initWithRootViewController:list];
    n1.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Meta" image:TFTTabIcon(0) tag:0];
    CoachViewController *coach = [CoachViewController new];
    UINavigationController *n2 = [[UINavigationController alloc] initWithRootViewController:coach];
    n2.tabBarItem = [[UITabBarItem alloc] initWithTitle:TFTL(@"HUD & AI", @"HUD & AI") image:TFTTabIcon(1) tag:1];
    TFTCompBuilderViewController *builder = [[TFTCompBuilderViewController alloc] initWithComp:nil];
    UINavigationController *n3 = [[UINavigationController alloc] initWithRootViewController:builder];
    n3.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Build" image:TFTTabIcon(2) tag:2];
    UITabBarController *tabs = [UITabBarController new];
    tabs.viewControllers = @[n1, n2, n3];
    tabs.tabBar.tintColor = [UIColor colorWithRed:1.0 green:0.80 blue:0.35 alpha:1];
    UITabBarAppearance *tabApp = [UITabBarAppearance new];
    [tabApp configureWithDefaultBackground];
    tabApp.backgroundEffect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark];
    tabs.tabBar.standardAppearance = tabApp;
    UINavigationBarAppearance *navApp = [UINavigationBarAppearance new];
    [navApp configureWithDefaultBackground];
    navApp.backgroundEffect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark];
    navApp.titleTextAttributes = @{NSFontAttributeName: TFTRoundedFont(17, UIFontWeightBold), NSForegroundColorAttributeName: UIColor.whiteColor};
    UINavigationBar.appearance.standardAppearance = navApp;
    UINavigationBar.appearance.scrollEdgeAppearance = navApp;
    UINavigationBar.appearance.tintColor = [UIColor colorWithRed:1.0 green:0.80 blue:0.35 alpha:1];
    if (@available(iOS 15.0, *)) tabs.tabBar.scrollEdgeAppearance = tabApp;
    NSDictionary *attrs = @{NSFontAttributeName: TFTRoundedFont(14, UIFontWeightSemibold)};
    for (UIViewController *vc in tabs.viewControllers) [vc.tabBarItem setTitleTextAttributes:attrs forState:UIControlStateNormal];
    self.window.rootViewController = tabs;
    [coach loadViewIfNeeded];   // nạp model, HUD, PiP, nút nổi ngay từ đầu
    dispatch_async(dispatch_get_main_queue(), ^{ [coach attachBubbleToWindow:self.window]; });
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
