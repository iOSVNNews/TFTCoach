#import "tft_screen_link.h"
#import "tft_comp_views.h"
#import "tft_lang.h"
#import <ReplayKit/ReplayKit.h>
#import <AVFoundation/AVFoundation.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <fcntl.h>
#include <unistd.h>

NSString *const TFTScreenStateNotification = @"TFTScreenStateNotification";
static const uint16_t kTFTLinkPort = 47823;

// Giữ app chạy nền khi đang Live (iOS dừng app ở nền sau vài giây nếu không có âm thanh/PiP):
// phát âm thanh im lặng, trộn chung với tiếng game nên không ảnh hưởng gì.
@interface TFTKeepAlive : NSObject
+ (void)setActive:(BOOL)on;
@end

@implementation TFTKeepAlive
static AVAudioPlayer *gSilence;

static NSData *SilentWAV(void) {
    const uint32_t rate = 8000, n = rate;   // 1 giây, 8 kHz, 16-bit mono
    NSMutableData *d = [NSMutableData data];
    uint32_t dataLen = n * 2, riffLen = 36 + dataLen, fmtLen = 16, byteRate = rate * 2;
    uint16_t pcm = 1, ch = 1, align = 2, bits = 16;
    [d appendBytes:"RIFF" length:4]; [d appendBytes:&riffLen length:4]; [d appendBytes:"WAVE" length:4];
    [d appendBytes:"fmt " length:4]; [d appendBytes:&fmtLen length:4]; [d appendBytes:&pcm length:2]; [d appendBytes:&ch length:2];
    [d appendBytes:&rate length:4]; [d appendBytes:&byteRate length:4]; [d appendBytes:&align length:2]; [d appendBytes:&bits length:2];
    [d appendBytes:"data" length:4]; [d appendBytes:&dataLen length:4];
    [d increaseLengthBy:dataLen];
    return d;
}

+ (void)setActive:(BOOL)on {
    if (on) {
        if (gSilence.isPlaying) return;
        [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback withOptions:AVAudioSessionCategoryOptionMixWithOthers error:nil];
        [[AVAudioSession sharedInstance] setActive:YES error:nil];
        if (!gSilence) {
            gSilence = [[AVAudioPlayer alloc] initWithData:SilentWAV() error:nil];
            gSilence.numberOfLoops = -1;
            gSilence.volume = 0;
        }
        [gSilence play];
    } else if (gSilence.isPlaying) {
        [gSilence stop];
    }
}
@end

@implementation TFTScreenLink {
    int _fd;
    dispatch_source_t _src;
    dispatch_queue_t _q;
}

+ (instancetype)shared {
    static TFTScreenLink *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [TFTScreenLink new]; });
    return s;
}

- (void)start {
    if (_src) return;
    _q = dispatch_queue_create("tft.link", DISPATCH_QUEUE_SERIAL);
    _fd = socket(AF_INET, SOCK_STREAM, 0);
    if (_fd < 0) return;
    int one = 1;
    setsockopt(_fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
    struct sockaddr_in a = {0};
    a.sin_len = sizeof a;
    a.sin_family = AF_INET;
    a.sin_port = htons(kTFTLinkPort);
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(_fd, (struct sockaddr *)&a, sizeof a) != 0 || listen(_fd, 8) != 0) { close(_fd); _fd = -1; return; }
    fcntl(_fd, F_SETFL, fcntl(_fd, F_GETFL, 0) | O_NONBLOCK);
    _src = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)_fd, 0, _q);
    __weak typeof(self) w = self;
    dispatch_source_set_event_handler(_src, ^{ [w acceptAll]; });
    dispatch_resume(_src);
}

- (void)acceptAll {
    for (;;) {
        int c = accept(_fd, NULL, NULL);
        if (c < 0) return;
        int one = 1;
        setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
        struct timeval tv = {0, 300000};
        setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
        NSMutableData *buf = [NSMutableData data];
        char tmp[16384];
        for (int i = 0; i < 400 && buf.length < 1024 * 1024; i++) {   // tin có ảnh hàng đồ: vài chục KB
            ssize_t n = recv(c, tmp, sizeof tmp, 0);
            if (n <= 0) break;
            [buf appendBytes:tmp length:(NSUInteger)n];
            if (memchr(tmp, '\n', (size_t)n)) break;
        }
        // trả lời chế độ hiệu năng cho Live
        NSInteger perf = [NSUserDefaults.standardUserDefaults objectForKey:@"livePerf"] ? [NSUserDefaults.standardUserDefaults integerForKey:@"livePerf"] : 1;
        NSData *reply = [[NSString stringWithFormat:@"{\"perf\":%ld}\n", (long)perf] dataUsingEncoding:NSUTF8StringEncoding];
        send(c, reply.bytes, reply.length, 0);
        close(c);
        NSDictionary *st = buf.length ? [NSJSONSerialization JSONObjectWithData:buf options:0 error:nil] : nil;
        if (![st isKindOfClass:NSDictionary.class]) continue;
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL wasLive = self->_live;
            self->_live = [st[@"live"] boolValue];
            if (self->_live != wasLive || self->_live) [TFTKeepAlive setActive:self->_live];
            self->_lastState = st;
            self->_lastTime = CFAbsoluteTimeGetCurrent();
            [NSNotificationCenter.defaultCenter postNotificationName:TFTScreenStateNotification object:self userInfo:st];
        });
    }
}
@end


NSString *TFTLivePhase(void) {
    TFTScreenLink *L = [TFTScreenLink shared];
    if (!L.live || CFAbsoluteTimeGetCurrent() - L.lastTime > 20) return nil;
    NSString *p = L.lastState[@"phase"];
    if ([p isKindOfClass:NSString.class] && p.length) return p;
    return [L.lastState[@"round"] isKindOfClass:NSString.class] ? @"match" : nil;
}

NSString *TFTLivePhaseText(NSString *phase) {
    if ([phase isEqualToString:@"launch"]) return TFTL(@"Đang vào game", @"Opening the game");
    if ([phase isEqualToString:@"lobby"]) return TFTL(@"Sảnh chờ", @"Lobby");
    if ([phase isEqualToString:@"queue"]) return TFTL(@"Đang tìm trận", @"In queue");
    if ([phase isEqualToString:@"found"]) return TFTL(@"Đã tìm thấy trận", @"Match found");
    if ([phase isEqualToString:@"loading"]) return TFTL(@"Đang vào trận", @"Loading into game");
    if ([phase isEqualToString:@"match"]) return TFTL(@"Trong trận", @"In game");
    return TFTL(@"Chưa vào trận", @"Not in a game");
}

@implementation TFTLiveReaderView {
    RPSystemBroadcastPickerView *_picker;
    UIButton *_button;
    UILabel *_status, *_seen;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        [[TFTScreenLink shared] start];
        _picker = [[RPSystemBroadcastPickerView alloc] initWithFrame:CGRectMake(0, 0, 44, 44)];
        _picker.preferredExtension = [NSBundle.mainBundle.bundleIdentifier stringByAppendingString:@".ScreenReader"];
        _picker.showsMicrophoneButton = NO;
        _picker.alpha = 0.02;    // phủ trong suốt lên nút đỏ: chạm 1 lần là chạm thẳng vào nút phát của iOS
        _picker.userInteractionEnabled = YES;

        UIButtonConfiguration *c = [UIButtonConfiguration filledButtonConfiguration];
        c.baseBackgroundColor = [UIColor colorWithRed:0.85 green:0.22 blue:0.32 alpha:1];
        c.cornerStyle = UIButtonConfigurationCornerStyleLarge;
        c.image = TFTBadgeIcon(@"dot.radiowaves.left.and.right", [UIColor colorWithRed:1 green:0.4 blue:0.45 alpha:1], 28);
        c.imagePadding = 8;
        c.contentInsets = NSDirectionalEdgeInsetsMake(12, 12, 12, 12);
        c.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *in) {
            NSMutableDictionary *m = [in mutableCopy];
            m[NSFontAttributeName] = TFTRoundedFont(16, UIFontWeightBold);
            return m;
        };
        _button = [UIButton buttonWithConfiguration:c primaryAction:nil];
        TFTAddPressAnimation(_button);

        _status = [UILabel new];
        _status.font = TFTRoundedFont(14, UIFontWeightSemibold);
        _status.textColor = [UIColor colorWithWhite:0.85 alpha:1];
        _status.numberOfLines = 0;
        _seen = [UILabel new];
        _seen.font = TFTRoundedFont(11, UIFontWeightRegular);
        _seen.textColor = [UIColor colorWithWhite:0.5 alpha:1];
        _seen.numberOfLines = 2;

        UISegmentedControl *perf = [[UISegmentedControl alloc] initWithItems:@[TFTL(@"Mượt", @"Smooth"), TFTL(@"Cân bằng", @"Balanced"), TFTL(@"Tối đa", @"Max")]];
        NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
        perf.selectedSegmentIndex = [ud objectForKey:@"livePerf"] ? [ud integerForKey:@"livePerf"] : 1;
        [perf addTarget:self action:@selector(perfChanged:) forControlEvents:UIControlEventValueChanged];
        UILabel *perfHint = [UILabel new];
        perfHint.text = TFTL(@"Hiệu năng Live: Mượt = game ít giật nhất (đọc chậm hơn) · Tối đa = đọc nhanh nhất (nặng máy).",
                             @"Live performance: Smooth = least game stutter (slower reads) · Max = fastest reads (heavier).");
        perfHint.font = TFTRoundedFont(11, UIFontWeightRegular);
        perfHint.textColor = [UIColor colorWithWhite:0.55 alpha:1];
        perfHint.numberOfLines = 0;
        UIStackView *col = [[UIStackView alloc] initWithArrangedSubviews:@[_button, perf, perfHint, _status, _seen]];
        col.axis = UILayoutConstraintAxisVertical;
        col.spacing = 6;
        col.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:col];
        [self addSubview:_picker];   // trên cùng, đè đúng vị trí nút đỏ (xem layoutSubviews)
        [NSLayoutConstraint activateConstraints:@[
            [col.topAnchor constraintEqualToAnchor:self.topAnchor],
            [col.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [col.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [col.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        ]];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(update) name:TFTScreenStateNotification object:nil];
        [NSTimer scheduledTimerWithTimeInterval:3 target:self selector:@selector(update) userInfo:nil repeats:YES];
        [self update];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _picker.frame = [_button convertRect:_button.bounds toView:self];
    for (UIView *v in _picker.subviews) {
        v.frame = _picker.bounds;
        if ([v isKindOfClass:UIButton.class]) [(UIButton *)v setImage:nil forState:UIControlStateNormal];
    }
}

- (void)perfChanged:(UISegmentedControl *)seg {
    [NSUserDefaults.standardUserDefaults setInteger:seg.selectedSegmentIndex forKey:@"livePerf"];
    [[UISelectionFeedbackGenerator new] selectionChanged];
}

- (void)tapped {
    // Bấm nút thật bên trong RPSystemBroadcastPickerView để mở bảng Phát màn hình của iOS.
    for (UIView *v in _picker.subviews) {
        if ([v isKindOfClass:UIButton.class]) { [(UIButton *)v sendActionsForControlEvents:UIControlEventTouchUpInside]; return; }
    }
}

- (void)update {
    TFTScreenLink *L = [TFTScreenLink shared];
    BOOL fresh = L.live && CFAbsoluteTimeGetCurrent() - L.lastTime < 8;
    UIButtonConfiguration *c = _button.configuration;
    c.title = fresh ? TFTL(@"Đang Live · bấm để dừng", @"Live · tap to stop") : TFTL(@"Bắt đầu Live đọc màn hình", @"Start Live screen reading");
    c.baseBackgroundColor = fresh ? [UIColor colorWithRed:0.18 green:0.62 blue:0.42 alpha:1] : [UIColor colorWithRed:0.85 green:0.22 blue:0.32 alpha:1];
    _button.configuration = c;
    NSDictionary *st = L.lastState;
    if (fresh) {
        NSMutableArray *parts = [NSMutableArray array];
        [parts addObject:[NSString stringWithFormat:@"%@ %@", TFTL(@"Vòng", @"Round"), st[@"round"] ?: @"?"]];
        [parts addObject:[NSString stringWithFormat:@"%@ %@", TFTL(@"Vàng", @"Gold"), st[@"gold"] ?: @"?"]];
        [parts addObject:[NSString stringWithFormat:@"%@ %@", TFTL(@"Cấp", @"Level"), st[@"level"] ?: @"?"]];
        NSString *ph = TFTLivePhase();
        if (ph && ![ph isEqualToString:@"match"]) _status.text = [NSString stringWithFormat:@"%@: %@", TFTL(@"Trạng thái", @"State"), TFTLivePhaseText(ph)];
        else _status.text = [NSString stringWithFormat:@"%@: %@\n%@", TFTL(@"Đọc được", @"Reading"), [parts componentsJoinedByString:@" · "],
                             TFTL(@"Để HUD nổi ở góc trên bên trái, đừng che góc dưới phải (vàng) và hàng shop.", @"Keep the floating HUD top-left, away from gold (bottom-right) and the shop row.")];
        NSArray *seen = st[@"seen"];
        _seen.text = [seen isKindOfClass:NSArray.class] && seen.count ? [NSString stringWithFormat:@"OCR: %@", [seen componentsJoinedByString:@" | "]] : nil;
    } else {
        _status.text = TFTL(@"Bấm nút, chọn \"TFT Coach Live\" → Bắt đầu phát, rồi mở game. App tự đọc vòng, vàng, cấp và tự bật HUD nổi. Kéo HUD nổi lên GÓC TRÊN BÊN TRÁI để không che số vàng và shop. Nếu đã phát mà dòng này không đổi thành \"Đọc được…\", nghĩa là app chưa nhận được hình từ Live.",
                            @"Tap, pick \"TFT Coach Live\" → Start Broadcast, then open the game. The app reads round, gold and level from the screen. Turn on Floating HUD to see tips while playing.");
        _seen.text = nil;
    }
}
@end
