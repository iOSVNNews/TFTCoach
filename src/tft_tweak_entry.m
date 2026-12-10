// Optional dylib entry point for TrollStore / jailbreak tweak injection into TFT.
// Renders a collapsible top-left HUD overlay over the game and consumes snapshots
// pushed via tft_hook_bridge.h (e.g., from an external Il2Cpp/memory provider).
#import <UIKit/UIKit.h>
#import "tft_comp_advisor.h"
#import "tft_engine.h"
#import "tft_hook_bridge.h"
#import "tft_hud_overlay.h"
#import "tft_predictor.h"

static NSString *const kTweakDecisionPrompt =
    @"Bạn là huấn luyện viên TFT Set 19 cấp Thách Đấu, điều khiển tool tự chơi. Đọc trạng thái và chỉ trả lời đúng một object JSON theo yêu cầu.";

@interface TFTPassThroughWindow : UIWindow
@property (nonatomic, copy) NSArray<UIView *> *interactiveViews;
@end

@implementation TFTPassThroughWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:point withEvent:event];
    if (!v || v == self || v == self.rootViewController.view) return nil;
    for (UIView *target in self.interactiveViews) {
        if (!target.hidden && [v isDescendantOfView:target]) return v;
    }
    return nil;
}
@end

@interface TFTTweakOverlayManager : NSObject
+ (instancetype)shared;
- (void)start;
@end

@implementation TFTTweakOverlayManager {
    TFTPassThroughWindow *_window;
    TFTCoachHUDView *_hud;
    UIButton *_toggleBtn;
    BOOL _collapsed;
    BOOL _busy;
    tft_engine *_engine;
    tft_predictor_state _predictor;
    tft_parsed_state _parsed;
    uint64_t _lastSeq;
    dispatch_queue_t _queue;
    NSTimer *_pollTimer;
    NSString *_lastThink;
    NSString *_lastDecision;
    NSString *_lastPrompt;
    int _compIndex;
    double _lastSecs;
}

+ (instancetype)shared {
    static TFTTweakOverlayManager *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [TFTTweakOverlayManager new]; });
    return s;
}

- (instancetype)init {
    if ((self = [super init])) {
        _queue = dispatch_queue_create("tft.tweak.engine", DISPATCH_QUEUE_SERIAL);
        NSString *cid = [NSUserDefaults.standardUserDefaults stringForKey:@"selectedCompId"];
        _compIndex = tft_comp_find_by_id(cid.UTF8String);
        tft_predictor_init(&_predictor);
        NSString *statePath = [self stateFilePath];
        if (statePath) tft_predictor_load(&_predictor, statePath.UTF8String);
    }
    return self;
}

- (NSString *)docsPath {
    return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
}

- (NSString *)stateFilePath {
    return [[self docsPath] stringByAppendingPathComponent:@"tft_coach_state.json"];
}

- (NSString *)findModelPath {
    NSArray<NSString *> *candidates = @[
        [[self docsPath] stringByAppendingPathComponent:@"tft-qwen3-0.6b-q8_0.gguf"],
        @"/var/mobile/Documents/tft-qwen3-0.6b-q8_0.gguf",
        @"/var/jb/var/mobile/Documents/tft-qwen3-0.6b-q8_0.gguf",
    ];
    for (NSString *p in candidates) {
        if ([NSFileManager.defaultManager fileExistsAtPath:p]) return p;
    }
    return nil;
}

- (void)start {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self setupOverlayWindow];
        [self loadModelAsync];
        self->_pollTimer = [NSTimer scheduledTimerWithTimeInterval:0.75
                                                            target:self
                                                          selector:@selector(pollTick)
                                                          userInfo:nil
                                                           repeats:YES];
    });
}

- (void)setupOverlayWindow {
    if (_window) return;
    UIWindowScene *activeScene = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (sc.activationState == UISceneActivationStateForegroundActive && [sc isKindOfClass:[UIWindowScene class]]) {
            activeScene = (UIWindowScene *)sc;
            break;
        }
    }
    _window = activeScene ? [[TFTPassThroughWindow alloc] initWithWindowScene:activeScene]
                          : [[TFTPassThroughWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    _window.windowLevel = UIWindowLevelStatusBar + 50;
    _window.backgroundColor = UIColor.clearColor;
    _window.rootViewController = [UIViewController new];
    _window.rootViewController.view.backgroundColor = UIColor.clearColor;

    UIView *root = _window.rootViewController.view;
    _hud = [TFTCoachHUDView new];
    _hud.hudFontSize = 11.0;
    _hud.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:_hud];

    _toggleBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [_toggleBtn setTitle:@"AI" forState:UIControlStateNormal];
    _toggleBtn.titleLabel.font = [UIFont boldSystemFontOfSize:11];
    _toggleBtn.backgroundColor = [UIColor colorWithRed:0.10 green:0.14 blue:0.22 alpha:0.90];
    [_toggleBtn setTitleColor:[UIColor colorWithRed:0.96 green:0.78 blue:0.35 alpha:1.0] forState:UIControlStateNormal];
    _toggleBtn.layer.cornerRadius = 11.0;
    _toggleBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [_toggleBtn addTarget:self action:@selector(toggleCollapse) forControlEvents:UIControlEventTouchUpInside];
    [root addSubview:_toggleBtn];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [_hud addGestureRecognizer:pan];

    UILayoutGuide *safe = root.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_hud.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8.0],
        [_hud.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12.0],
        [_hud.widthAnchor constraintLessThanOrEqualToConstant:360.0],

        [_toggleBtn.topAnchor constraintEqualToAnchor:_hud.topAnchor constant:4.0],
        [_toggleBtn.leadingAnchor constraintEqualToAnchor:_hud.trailingAnchor constant:6.0],
        [_toggleBtn.widthAnchor constraintEqualToConstant:28.0],
        [_toggleBtn.heightAnchor constraintEqualToConstant:22.0],
    ]];

    _window.interactiveViews = @[_hud, _toggleBtn];
    _window.hidden = NO;
    [self refreshHUDText];
}

- (void)toggleCollapse {
    _collapsed = !_collapsed;
    _hud.hidden = _collapsed;
    _window.interactiveViews = _collapsed ? @[_toggleBtn] : @[_hud, _toggleBtn];
}

- (void)handlePan:(UIPanGestureRecognizer *)g {
    CGPoint t = [g translationInView:_window];
    _hud.center = CGPointMake(_hud.center.x + t.x, _hud.center.y + t.y);
    [g setTranslation:CGPointZero inView:_window];
}

- (void)loadModelAsync {
    NSString *path = [self findModelPath];
    if (!path) {
        _lastDecision = @"Chưa tìm thấy tft-qwen3-0.6b-q8_0.gguf trong Documents.";
        [self refreshHUDText];
        return;
    }
    dispatch_async(_queue, ^{
        char err[256] = {0};
        tft_engine *e = tft_engine_load(path.fileSystemRepresentation, 99, 2048, err, sizeof err);
        if (!e) e = tft_engine_load(path.fileSystemRepresentation, 0, 2048, err, sizeof err);
        NSString *errMsg = [NSString stringWithUTF8String:err] ?: @"";
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_engine = e;
            if (!e) {
                self->_lastDecision = [NSString stringWithFormat:@"Lỗi nạp model: %@", errMsg];
            } else if (!tft_hook_has_provider()) {
                self->_lastDecision = @"Model sẵn sàng · chờ provider hook dữ liệu game.";
            }
            [self refreshHUDText];
        });
    });
}

- (void)pollTick {
    tft_hook_refresh_from_provider();
    tft_live_snapshot snap;
    if (!tft_hook_poll_snapshot(&snap, &_lastSeq)) return;

    if (snap.has_lp && snap.rank_name[0]) {
        tft_predictor_set_rank(&_predictor, snap.rank_name, snap.lp);
    }

    char promptBuf[4096];
    tft_hook_build_prompt(&snap, promptBuf, sizeof(promptBuf));
    char injected[4096];
    tft_comp_inject_into_prompt(tft_comp_get(_compIndex), promptBuf, injected, sizeof(injected));
    _lastPrompt = [NSString stringWithUTF8String:(injected[0] ? injected : promptBuf)];
    _parsed = tft_parse_state_text(_lastPrompt.UTF8String ?: "");
    tft_predictor_eval_round(&_predictor, &_parsed);
    [self refreshHUDText];

    if (_engine && !_busy) {
        [self runInferenceWithPrompt:_lastPrompt];
    }
}

static bool TweakPieceCB(const char *utf8, void *user) {
    [(__bridge NSMutableString *)user appendString:[NSString stringWithUTF8String:utf8] ?: @""];
    return true;
}

- (void)runInferenceWithPrompt:(NSString *)prompt {
    _busy = YES;
    tft_engine *engine = _engine;
    tft_parsed_state stCopy = _parsed;
    dispatch_async(_queue, ^{
        NSMutableString *raw = [NSMutableString string];
        char err[256] = {0};
        double tps = 0;
        NSDate *t0 = [NSDate date];
        int n = tft_engine_generate(engine, kTweakDecisionPrompt.UTF8String, prompt.UTF8String,
                                    360, 0.2f, TweakPieceCB, (__bridge void *)raw, &tps, err, sizeof err);
        double elapsed = -[t0 timeIntervalSinceNow];

        NSString *think = @"";
        NSString *ans = raw;
        NSRange open = [raw rangeOfString:@"<think>"];
        NSRange close = [raw rangeOfString:@"</think>"];
        if (close.location != NSNotFound) {
            NSUInteger s = open.location != NSNotFound ? NSMaxRange(open) : 0;
            if (close.location >= s) think = [raw substringWithRange:NSMakeRange(s, close.location - s)];
            ans = [raw substringFromIndex:NSMaxRange(close)];
        }
        NSCharacterSet *ws = NSCharacterSet.whitespaceAndNewlineCharacterSet;
        think = [think stringByTrimmingCharactersInSet:ws];
        ans = [ans stringByTrimmingCharactersInSet:ws];

        NSString *compact = ans;
        NSRange l = [ans rangeOfString:@"{"];
        NSRange r = [ans rangeOfString:@"}" options:NSBackwardsSearch];
        if (l.location != NSNotFound && r.location != NSNotFound && r.location > l.location) {
            NSString *json = [ans substringWithRange:NSMakeRange(l.location, r.location - l.location + 1)];
            char cbuf[512];
            tft_format_compact_decision_line(&stCopy, json.UTF8String, cbuf, sizeof(cbuf));
            if (cbuf[0]) compact = [NSString stringWithUTF8String:cbuf];
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            self->_busy = NO;
            if (n > 0) {
                self->_lastSecs = elapsed;
                self->_lastThink = think;
                self->_lastDecision = compact;
            }
            [self refreshHUDText];
        });
    });
}

- (void)refreshHUDText {
    tft_econ_advice adv = tft_advise_economy(tft_comp_get(_compIndex), &_parsed, _lastPrompt.UTF8String ?: "");
    char hudBuf[2400];
    tft_format_hud_text_full(&_predictor, &_parsed, _lastSecs,
                             adv.alert_line, adv.shop_hits,
                             _lastThink.UTF8String, _lastDecision.UTF8String,
                             hudBuf, sizeof(hudBuf));
    [_hud updateWithHUDText:[NSString stringWithUTF8String:hudBuf]];
}

@end

__attribute__((constructor))
static void tft_tweak_init(void) {
    [[TFTTweakOverlayManager shared] start];
}
