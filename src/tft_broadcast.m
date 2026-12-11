// TFTScreenReader.appex — Broadcast Upload Extension (ReplayKit).
// Người chơi tự bấm "Bắt đầu Live" → iOS gửi khung hình màn hình cho extension này.
// Extension đọc chữ hiển thị trên màn hình (vòng "3-2", số vàng, cấp) bằng Vision OCR
// rồi gửi kết quả cho app TFTCoach qua 127.0.0.1. Không chạm vào game, không đọc bộ nhớ.
#import <Foundation/Foundation.h>
#import <ReplayKit/ReplayKit.h>
#import <Vision/Vision.h>
#import <CoreMedia/CoreMedia.h>
#import <ImageIO/ImageIO.h>
#import <CoreImage/CoreImage.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <fcntl.h>
#include <unistd.h>
#include <poll.h>

static const uint16_t kTFTLinkPort = 47823;

@interface TFTSampleHandler : RPBroadcastSampleHandler
@end

@implementation TFTSampleHandler {
    dispatch_queue_t _q;
    CFAbsoluteTime _last;
    BOOL _busy;
    NSString *_candRound, *_round;
    NSInteger _candGold, _gold, _candLevel, _level;
    int _goldHits, _levelHits, _roundHits;
}

- (void)broadcastStartedWithSetupInfo:(NSDictionary<NSString *, NSObject *> *)setupInfo {
    _q = dispatch_queue_create("tft.ocr", DISPATCH_QUEUE_SERIAL);
    _gold = _level = _candGold = _candLevel = -1;
    [self send:@{@"live": @YES}];
}

- (void)broadcastFinished { [self send:@{@"live": @NO}]; }
- (void)broadcastPaused {}
- (void)broadcastResumed {}

- (void)processSampleBuffer:(CMSampleBufferRef)sampleBuffer withType:(RPSampleBufferType)sampleBufferType {
    if (sampleBufferType != RPSampleBufferTypeVideo) return;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (_busy || now - _last < 1.0) return;   // ~1 lần/giây, tiết kiệm pin và bộ nhớ (giới hạn 50MB)
    CVPixelBufferRef px = CMSampleBufferGetImageBuffer(sampleBuffer);
    if (!px) return;
    _last = now;
    _busy = YES;
    CGImagePropertyOrientation ori = kCGImagePropertyOrientationUp;
    NSNumber *o = (__bridge NSNumber *)CMGetAttachment(sampleBuffer, (__bridge CFStringRef)RPVideoSampleOrientationKey, NULL);
    if (o) ori = (CGImagePropertyOrientation)o.unsignedIntValue;
    CVPixelBufferRetain(px);
    dispatch_async(_q, ^{
        @autoreleasepool { [self readFrame:px orientation:ori]; }
        CVPixelBufferRelease(px);
        self->_busy = NO;
    });
}

static VNRecognizeTextRequest *MakeRequest(void) {
    VNRecognizeTextRequest *r = [VNRecognizeTextRequest new];
    r.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
    r.usesLanguageCorrection = NO;
    r.minimumTextHeight = 0.015;
    return r;
}

static NSString *Fold(NSString *s) {
    return [[s stringByFoldingWithOptions:NSDiacriticInsensitiveSearch | NSCaseInsensitiveSearch locale:nil] lowercaseString];
}

// Một vùng ảnh đã xoay đúng chiều và thu nhỏ (extension chỉ được dùng ~50MB RAM).
static CGImageRef CropScaled(CIImage *img, CIContext *ctx, CGRect norm, CGFloat maxW) CF_RETURNS_RETAINED {
    CGRect e = img.extent;
    CGRect r = CGRectMake(e.origin.x + norm.origin.x * e.size.width, e.origin.y + norm.origin.y * e.size.height,
                          norm.size.width * e.size.width, norm.size.height * e.size.height);
    CIImage *c = [img imageByCroppingToRect:r];
    CGFloat sc = MIN(1.0, maxW / r.size.width);
    c = [c imageByApplyingTransform:CGAffineTransformMakeScale(sc, sc)];
    return [ctx createCGImage:c fromRect:c.extent];
}

- (void)readFrame:(CVPixelBufferRef)px orientation:(CGImagePropertyOrientation)ori {
    static CIContext *ctx;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ ctx = [CIContext contextWithOptions:@{kCIContextCacheIntermediates: @NO, kCIContextUseSoftwareRenderer: @NO}]; });
    CIImage *img = [[CIImage imageWithCVPixelBuffer:px] imageByApplyingCGOrientation:ori];
    img = [img imageByApplyingTransform:CGAffineTransformMakeTranslation(-img.extent.origin.x, -img.extent.origin.y)];
    // Vùng trên (vòng đấu) và vùng dưới (vàng, cấp). Toạ độ chuẩn hoá, gốc dưới-trái.
    CGRect topROI = CGRectMake(0.15, 0.70, 0.70, 0.30);
    CGRect botROI = CGRectMake(0.0, 0.0, 1.0, 0.45);
    CGImageRef topImg = CropScaled(img, ctx, topROI, 1100);
    CGImageRef botImg = CropScaled(img, ctx, botROI, 1400);
    VNRecognizeTextRequest *top = MakeRequest(), *bot = MakeRequest();
    if (topImg) [[[VNImageRequestHandler alloc] initWithCGImage:topImg options:@{}] performRequests:@[top] error:nil];
    if (botImg) [[[VNImageRequestHandler alloc] initWithCGImage:botImg options:@{}] performRequests:@[bot] error:nil];
    if (topImg) CGImageRelease(topImg);
    if (botImg) CGImageRelease(botImg);

    NSRegularExpression *roundRe = [NSRegularExpression regularExpressionWithPattern:@"(?:^|[^0-9])([1-7])\\s*[-–—]\\s*([1-7])(?:[^0-9]|$)" options:0 error:nil];
    NSRegularExpression *levelRe = [NSRegularExpression regularExpressionWithPattern:@"(cap|lv\\.?|lvl|level)\\s*:?\\s*(\\d{1,2})" options:0 error:nil];
    NSRegularExpression *numRe = [NSRegularExpression regularExpressionWithPattern:@"^\\s*(\\d{1,3})\\s*$" options:0 error:nil];

    NSMutableArray *seen = [NSMutableArray array];
    NSString *round = nil; float roundConf = 0;
    for (VNRecognizedTextObservation *ob in top.results) {
        VNRecognizedText *t = [ob topCandidates:1].firstObject;
        if (!t) continue;
        [seen addObject:t.string];
        NSTextCheckingResult *m = [roundRe firstMatchInString:t.string options:0 range:NSMakeRange(0, t.string.length)];
        if (m && t.confidence > roundConf) {
            round = [NSString stringWithFormat:@"%@-%@", [t.string substringWithRange:[m rangeAtIndex:1]], [t.string substringWithRange:[m rangeAtIndex:2]]];
            roundConf = t.confidence;
        }
    }

    NSInteger level = -1, gold = -1; CGFloat goldH = 0;
    for (VNRecognizedTextObservation *ob in bot.results) {
        VNRecognizedText *t = [ob topCandidates:1].firstObject;
        if (!t) continue;
        [seen addObject:t.string];
        NSString *f = Fold(t.string);
        NSTextCheckingResult *lm = [levelRe firstMatchInString:f options:0 range:NSMakeRange(0, f.length)];
        if (lm) {
            NSInteger L = [[f substringWithRange:[lm rangeAtIndex:2]] integerValue];
            if (L >= 1 && L <= 10) level = L;
            continue;
        }
        // Vàng: một số đứng riêng, gần giữa màn hình phía dưới, chữ to nhất.
        NSTextCheckingResult *nm = [numRe firstMatchInString:t.string options:0 range:NSMakeRange(0, t.string.length)];
        if (!nm) continue;
        CGRect bb = ob.boundingBox;   // chuẩn hoá theo ROI
        CGFloat cx = botROI.origin.x + (bb.origin.x + bb.size.width / 2) * botROI.size.width;
        CGFloat hgt = bb.size.height * botROI.size.height;
        if (cx < 0.22 || cx > 0.78) continue;
        NSInteger g = [[t.string substringWithRange:[nm rangeAtIndex:1]] integerValue];
        if (g > 300) continue;
        if (hgt > goldH) { goldH = hgt; gold = g; }
    }

    // Chỉ chấp nhận khi đọc giống nhau 2 lần liên tiếp để tránh nhiễu.
    BOOL changed = NO;
    if (round) {
        if ([round isEqualToString:_candRound]) { if (++_roundHits >= 2 && ![round isEqualToString:_round]) { _round = round; changed = YES; } }
        else { _candRound = round; _roundHits = 1; }
    }
    if (gold >= 0) {
        if (gold == _candGold) { if (++_goldHits >= 2 && gold != _gold) { _gold = gold; changed = YES; } }
        else { _candGold = gold; _goldHits = 1; }
    }
    if (level > 0) {
        if (level == _candLevel) { if (++_levelHits >= 2 && level != _level) { _level = level; changed = YES; } }
        else { _candLevel = level; _levelHits = 1; }
    }
    NSMutableDictionary *msg = [NSMutableDictionary dictionaryWithDictionary:@{@"live": @YES, @"seen": [seen subarrayWithRange:NSMakeRange(0, MIN(seen.count, 14))]}];
    if (_round) msg[@"round"] = _round;
    if (_gold >= 0) msg[@"gold"] = @(_gold);
    if (_level > 0) msg[@"level"] = @(_level);
    msg[@"changed"] = @(changed);
    [self send:msg];
}

- (void)send:(NSDictionary *)msg {
    NSMutableData *d = [[NSJSONSerialization dataWithJSONObject:msg options:0 error:nil] mutableCopy];
    if (!d) return;
    [d appendBytes:"\n" length:1];
    int s = socket(AF_INET, SOCK_STREAM, 0);
    if (s < 0) return;
    int one = 1;
    setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
    fcntl(s, F_SETFL, fcntl(s, F_GETFL, 0) | O_NONBLOCK);
    struct sockaddr_in a = {0};
    a.sin_len = sizeof a;
    a.sin_family = AF_INET;
    a.sin_port = htons(kTFTLinkPort);
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    connect(s, (struct sockaddr *)&a, sizeof a);
    struct pollfd p = {s, POLLOUT, 0};
    if (poll(&p, 1, 300) == 1 && (p.revents & POLLOUT)) {
        int err = 0; socklen_t len = sizeof err;
        getsockopt(s, SOL_SOCKET, SO_ERROR, &err, &len);
        if (!err) send(s, d.bytes, d.length, 0);
    }
    close(s);
}
@end
