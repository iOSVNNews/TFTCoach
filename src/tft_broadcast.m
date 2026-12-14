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
    NSUInteger _frame;
    NSString *_resultRound, *_result;       // thắng/thua của vòng gần nhất
    CFAbsoluteTime _roundSeenAt;            // lần cuối thấy chữ vòng đấu
    NSString *_phase, *_candPhase;          // lobby / queue / found / loading / match
    int _phaseHits;
    BOOL _rotated, _rotateLeft, _sawLandscape;
    BOOL _flip;                 // hình bị ngược 180° → lật lại
    int _miss;                  // số khung liên tiếp không đọc được gì trong trận
    NSArray *_listTexts, *_midTexts, *_traitTexts;
    int _perf;                     // 0 = Mượt, 1 = Cân bằng (mặc định), 2 = Tối đa — app gửi về qua socket
    NSString *_invJPEG;            // ảnh hàng đồ bên trái (base64) để app so với icon trang bị
    BOOL _invDirty;                // chỉ gửi inv khi mới chụp lại để tiết kiệm RAM/socket
    CFAbsoluteTime _invAt;
    NSInteger _xpCur, _xpNeed;
    NSArray *_lastShop;
    NSInteger _placement;                   // hạng cuối trận (0 = chưa có)
}

- (void)broadcastStartedWithSetupInfo:(NSDictionary<NSString *, NSObject *> *)setupInfo {
    _q = dispatch_queue_create("tft.ocr", DISPATCH_QUEUE_SERIAL);
    _gold = _level = _candGold = _candLevel = -1;
    _perf = 1;
    [self send:@{@"live": @YES}];
}

- (void)broadcastFinished { [self send:@{@"live": @NO}]; }
- (void)broadcastPaused {}
- (void)broadcastResumed {}

- (void)processSampleBuffer:(CMSampleBufferRef)sampleBuffer withType:(RPSampleBufferType)sampleBufferType {
    if (sampleBufferType != RPSampleBufferTypeVideo) return;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    double interval = _perf == 2 ? 0.5 : (_perf == 0 ? 1.1 : 0.75);   // Tối đa / Mượt / Cân bằng
    if (_busy || now - _last < interval) return;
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

// Ngôn ngữ nhận dạng: tiếng Việt trước (iOS 17+ có), rồi tiếng Anh — đọc đúng dấu tên tướng, lõi, trang bị.
static NSArray<NSString *> *OCRLanguages(void) {
    static NSArray *langs;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        VNRecognizeTextRequest *probe = [VNRecognizeTextRequest new];
        probe.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
        NSArray *sup = [probe supportedRecognitionLanguagesAndReturnError:nil] ?: @[];
        NSMutableArray *l = [NSMutableArray array];
        for (NSString *x in sup) if ([x.lowercaseString hasPrefix:@"vi"]) { [l addObject:x]; break; }
        [l addObject:@"en-US"];
        langs = l;
    });
    return langs;
}

static VNRecognizeTextRequest *SharedTextRequest(CGFloat minHeight) {
    VNRecognizeTextRequest *r = [VNRecognizeTextRequest new];
    r.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
    r.recognitionLanguages = OCRLanguages();
    r.usesLanguageCorrection = NO;
    r.minimumTextHeight = minHeight;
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
    CGFloat sc = MIN(1.0, maxW / MAX(1.0, r.size.width));
    c = [c imageByApplyingTransform:CGAffineTransformMakeScale(sc, sc)];
    c = [c imageByApplyingTransform:CGAffineTransformMakeTranslation(-c.extent.origin.x, -c.extent.origin.y)];
    return [ctx createCGImage:c fromRect:c.extent];
}

static NSArray<VNRecognizedTextObservation *> *OCRWithHeight(CIImage *img, CIContext *ctx, CGRect roi, CGFloat maxW, CGFloat minH) {
    CGImageRef cg = CropScaled(img, ctx, roi, maxW);
    if (!cg) return @[];
    VNRecognizeTextRequest *r = SharedTextRequest(minH);
    [[[VNImageRequestHandler alloc] initWithCGImage:cg options:@{}] performRequests:@[r] error:nil];
    CGImageRelease(cg);
    return r.results ?: @[];
}

static NSArray<VNRecognizedTextObservation *> *OCR(CIImage *img, CIContext *ctx, CGRect roi, CGFloat maxW) {
    return OCRWithHeight(img, ctx, roi, maxW, 0.014);
}

// Tâm chữ theo toạ độ cả màn hình (chuẩn hoá, gốc dưới-trái).
static CGPoint Center(VNRecognizedTextObservation *ob, CGRect roi) {
    CGRect b = ob.boundingBox;
    return CGPointMake(roi.origin.x + (b.origin.x + b.size.width / 2) * roi.size.width,
                       roi.origin.y + (b.origin.y + b.size.height / 2) * roi.size.height);
}

// Chỉ lấy số trong chữ ngắn như "4", "@4", "e 32" (icon đồng xu hay bị đọc thành 1–2 ký tự lạ).
static NSInteger NumberIn(NSString *s) {
    static NSRegularExpression *re;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ re = [NSRegularExpression regularExpressionWithPattern:@"^\\D{0,2}\\s*(\\d{1,3})\\s*$" options:0 error:nil]; });
    NSTextCheckingResult *m = [re firstMatchInString:s options:0 range:NSMakeRange(0, s.length)];
    return m ? [[s substringWithRange:[m rangeAtIndex:1]] integerValue] : -1;
}

- (void)readFrame:(CVPixelBufferRef)px orientation:(CGImagePropertyOrientation)ori {
    static CIContext *ctx;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ ctx = [CIContext contextWithOptions:@{kCIContextCacheIntermediates: @NO, kCIContextUseSoftwareRenderer: @YES, kCIContextPriorityRequestLow: @YES}]; });   // dùng CPU, nhường GPU cho game
    CIImage *raw = [CIImage imageWithCVPixelBuffer:px];
    CIImage *img = [raw imageByApplyingCGOrientation:ori];
    img = [img imageByApplyingTransform:CGAffineTransformMakeTranslation(-img.extent.origin.x, -img.extent.origin.y)];
    BOOL wasPortraitBuffer = img.extent.size.height > img.extent.size.width;
    if (wasPortraitBuffer) {
        // Nếu đã từng thấy khung ngang tự nhiên mà giờ nhận khung dọc: thử xoay chỉ khi đang dùng chế độ _rotated,
        // còn không có thể người dùng đang mở app dọc (như TFTCoach). Nếu chưa thấy game hoặc đang ở _rotated, thử xoay 90°.
        if (_sawLandscape && !_rotated) {
            _invDirty = NO;
            [self send:[self stateMessageChanged:NO seen:@[]]];
            return;
        }
        CGImagePropertyOrientation rot = _rotateLeft ? kCGImagePropertyOrientationLeft : kCGImagePropertyOrientationRight;
        img = [img imageByApplyingCGOrientation:rot];
        img = [img imageByApplyingTransform:CGAffineTransformMakeTranslation(-img.extent.origin.x, -img.extent.origin.y)];
        _rotated = YES;
    } else {
        _rotated = NO;
        _sawLandscape = YES;
    }
    if (_flip) {
        img = [img imageByApplyingCGOrientation:kCGImagePropertyOrientationDown];
        img = [img imageByApplyingTransform:CGAffineTransformMakeTranslation(-img.extent.origin.x, -img.extent.origin.y)];
    }

    // Vị trí theo giao diện TFT mobile bản VN (màn hình ngang):
    CGRect roundROI = CGRectMake(0.30, 0.90, 0.42, 0.10);   // "1-3" giữa mép trên
    CGRect shopROI  = CGRectMake(0.34, 0.60, 0.66, 0.24);   // 5 thẻ shop (tên tướng) ở phía trên
    CGRect levelROI = CGRectMake(0.00, 0.00, 0.22, 0.26);   // "Mua XP", ô cấp, "0/2"
    CGRect goldROI  = CGRectMake(0.80, 0.00, 0.20, 0.40);   // nút vàng góc dưới phải, "Đổi lại"
    NSArray *roundObs, *levelObs, *goldObs, *shopObs, *midObs;
    @autoreleasepool { roundObs = OCRWithHeight(img, ctx, roundROI, 640, 0.025); }
    @autoreleasepool { levelObs = OCRWithHeight(img, ctx, levelROI, 480, 0.022); }
    @autoreleasepool { goldObs  = OCRWithHeight(img, ctx, goldROI, 480, 0.022); }
    if (wasPortraitBuffer && roundObs.count + levelObs.count + goldObs.count == 0) {
        _frame++;
        if (_frame % 3 == 0) _rotateLeft = !_rotateLeft;
        _invDirty = NO;
        [self send:[self stateMessageChanged:NO seen:@[]]];
        return;
    }
    if (wasPortraitBuffer) _sawLandscape = YES;

    // Vòng / cấp / vàng: mọi lần. Shop và giữa màn hình + danh sách: xen kẽ để mỗi lần đọc nhanh hơn.
    // Shop: mỗi 2 lần. Giữa màn hình + danh sách + tộc/hệ: Tối đa mỗi 2 lần, Cân bằng mỗi 3, Mượt mỗi 4.
    BOOL even = (_frame % 2 == 0);
    int slowEvery = _perf == 2 ? 2 : (_perf == 0 ? 4 : 3);
    BOOL slowTurn = (_frame % slowEvery) == 1;
    shopObs = @[];
    if (even) { @autoreleasepool { shopObs = OCRWithHeight(img, ctx, shopROI, _perf == 0 ? 800 : 1040, 0.015); } }
    CGRect midROI  = CGRectMake(0.06, 0.18, 0.88, 0.64);    // giữa: tên người chơi, thẻ lõi, Thắng/Thua
    CGRect listROI = CGRectMake(0.80, 0.22, 0.20, 0.72);    // danh sách người chơi + máu bên phải
    CGRect traitROI = CGRectMake(0.04, 0.30, 0.20, 0.62);   // bảng tộc/hệ bên trái (của sân đang xem)
    NSArray *listObs, *traitObs = @[];
    midObs = @[]; listObs = @[];
    if (slowTurn) {
        @autoreleasepool { midObs   = OCRWithHeight(img, ctx, midROI, _perf == 0 ? 800 : 1040, 0.014); }
        @autoreleasepool { listObs  = OCRWithHeight(img, ctx, listROI, 540, 0.015); }
        @autoreleasepool { traitObs = OCRWithHeight(img, ctx, traitROI, 540, 0.015); }
    }
    // Hàng đồ bên trái (2 cột ô đồ): gửi ảnh nhỏ ~1-3 giây/lần khi chụp mới, tránh gửi lặp mọi frame.
    _invDirty = NO;
    if (CFAbsoluteTimeGetCurrent() - _invAt > (_perf == 2 ? 1.0 : (_perf == 0 ? 3.0 : 2.0))) {
        _invAt = CFAbsoluteTimeGetCurrent();
        CGRect invROI = CGRectMake(0.050, 0.26, 0.105, 0.64);
        CGRect e = img.extent;
        CGRect r = CGRectMake(invROI.origin.x * e.size.width, invROI.origin.y * e.size.height, invROI.size.width * e.size.width, invROI.size.height * e.size.height);
        CIImage *c = [img imageByCroppingToRect:r];
        CGFloat sc = MIN(1.0, 180.0 / MAX(1.0, r.size.width));
        c = [c imageByApplyingTransform:CGAffineTransformMakeScale(sc, sc)];
        c = [c imageByApplyingTransform:CGAffineTransformMakeTranslation(-c.extent.origin.x, -c.extent.origin.y)];
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        NSData *jpg = [ctx JPEGRepresentationOfImage:c colorSpace:cs options:@{(id)kCGImageDestinationLossyCompressionQuality: @0.85}];
        CGColorSpaceRelease(cs);
        if (jpg.length) {
            _invJPEG = [jpg base64EncodedStringWithOptions:0];
            _invDirty = YES;
        }
    }
    NSMutableArray *tt = [NSMutableArray array];
    for (VNRecognizedTextObservation *ob in traitObs) {
        VNRecognizedText *t = [ob topCandidates:1].firstObject;
        if (!t) continue;
        CGPoint c = Center(ob, traitROI);
        [tt addObject:@[t.string, @(c.x), @(c.y)]];
    }
    NSMutableArray *lt = [NSMutableArray array], *mt = [NSMutableArray array];
    for (VNRecognizedTextObservation *ob in listObs) {
        VNRecognizedText *t = [ob topCandidates:1].firstObject;
        if (!t) continue;
        CGPoint c = Center(ob, listROI);
        [lt addObject:@[t.string, @(c.x), @(c.y)]];
    }
    for (VNRecognizedTextObservation *ob in midObs) {
        VNRecognizedText *t = [ob topCandidates:1].firstObject;
        if (!t || t.string.length < 2) continue;
        CGPoint c = Center(ob, midROI);
        if (mt.count < 40) [mt addObject:@[t.string, @(c.x), @(c.y)]];
    }
    _frame++;
    if (_rotated && roundObs.count + levelObs.count + goldObs.count == 0 && (_frame % 3 == 0)) _rotateLeft = !_rotateLeft;   // sai chiều → đổi

    NSRegularExpression *roundRe = [NSRegularExpression regularExpressionWithPattern:@"(?:^|[^0-9])([1-8])\\s*[-–—~]\\s*([1-7])(?:[^0-9]|$)" options:0 error:nil];
    NSRegularExpression *roundDotRe = [NSRegularExpression regularExpressionWithPattern:@"^\\s*([1-8])\\s*\\.\\s*([1-7])\\s*$" options:0 error:nil];
    NSRegularExpression *levelRe = [NSRegularExpression regularExpressionWithPattern:@"(cap|lv\\.?|lvl|level)\\s*:?\\s*(\\d{1,2})" options:0 error:nil];

    NSMutableArray *seen = [NSMutableArray array];
    NSString *round = nil; float roundConf = 0;
    for (VNRecognizedTextObservation *ob in roundObs) {
        VNRecognizedText *t = [ob topCandidates:1].firstObject;
        if (!t) continue;
        [seen addObject:t.string];
        NSTextCheckingResult *m = [roundRe firstMatchInString:t.string options:0 range:NSMakeRange(0, t.string.length)];
        if (!m) m = [roundDotRe firstMatchInString:t.string options:0 range:NSMakeRange(0, t.string.length)];
        if (m && t.confidence > roundConf) {
            round = [NSString stringWithFormat:@"%@-%@", [t.string substringWithRange:[m rangeAtIndex:1]], [t.string substringWithRange:[m rangeAtIndex:2]]];
            roundConf = t.confidence;
        }
    }

    // Cấp: số đứng riêng trong ô tròn cạnh nút "Mua XP" (không lấy giá XP, không lấy "0/2").
    NSInteger level = -1; float levelConf = 0;
    NSRegularExpression *xpRe = [NSRegularExpression regularExpressionWithPattern:@"(\\d{1,3})\\s*/\\s*(\\d{1,3})" options:0 error:nil];
    NSDictionary *xpToLevel = @{@2: @2, @6: @3, @10: @4, @20: @5, @36: @6, @48: @7, @60: @7, @68: @8, @72: @8, @76: @8, @80: @8, @84: @9, @100: @9};
    for (VNRecognizedTextObservation *ob in levelObs) {
        VNRecognizedText *t = [ob topCandidates:1].firstObject;
        if (!t) continue;
        NSTextCheckingResult *xm = [xpRe firstMatchInString:t.string options:0 range:NSMakeRange(0, t.string.length)];
        if (xm) {   // "2/6" → XP cần để lên cấp kế tiếp cho biết cấp hiện tại
            NSInteger cur = [[t.string substringWithRange:[xm rangeAtIndex:1]] integerValue];
            NSInteger need = [[t.string substringWithRange:[xm rangeAtIndex:2]] integerValue];
            NSNumber *L = xpToLevel[@(need)];
            if (L && cur <= need) { level = L.integerValue; levelConf = t.confidence; _xpCur = cur; _xpNeed = need; }
        }
    }
    for (VNRecognizedTextObservation *ob in levelObs) {
        if (level > 0) break;
        VNRecognizedText *t = [ob topCandidates:1].firstObject;
        if (!t) continue;
        [seen addObject:t.string];
        NSString *f = Fold(t.string);
        NSTextCheckingResult *lm = [levelRe firstMatchInString:f options:0 range:NSMakeRange(0, f.length)];
        if (lm) { NSInteger L = [[f substringWithRange:[lm rangeAtIndex:2]] integerValue]; if (L >= 1 && L <= 10) level = L; continue; }
        if ([f containsString:@"/"] || [f containsString:@"xp"] || [f containsString:@"mua"]) continue;
        CGPoint c = Center(ob, levelROI);
        NSInteger n = NumberIn(t.string);
        if (n >= 1 && n <= 10 && c.x > 0.112 && c.x < 0.19 && c.y < 0.12) level = n;   // giá XP nằm ở x≈0.10
    }

    // Vàng: số to nhất ở nút tròn góc dưới phải (bỏ dòng "Đổi lại 2").
    NSInteger gold = -1; CGFloat goldH = 0; float goldConf = 0;
    for (VNRecognizedTextObservation *ob in goldObs) {
        VNRecognizedText *t = [ob topCandidates:1].firstObject;
        if (!t) continue;
        [seen addObject:t.string];
        NSString *f = Fold(t.string);
        if ([f containsString:@"doi lai"] || [f containsString:@"reroll"] || [f containsString:@"refresh"] || [f containsString:@"mua"] || [f containsString:@"buy"]) continue;
        CGPoint c = Center(ob, goldROI);
        if (c.y > 0.25) continue;   // phía trên là nút Đổi lại
        NSInteger n = NumberIn(t.string);
        CGFloat hgt = ob.boundingBox.size.height * goldROI.size.height;
        if (n >= 0 && n <= 300 && hgt > goldH) { goldH = hgt; gold = n; goldConf = t.confidence; }
    }

    // Shop: chữ trên các thẻ (app dò tên tướng). Chỉ hàng tên ở đáy thẻ.
    NSMutableArray *bottomTexts = [NSMutableArray array];
    for (VNRecognizedTextObservation *ob in shopObs) {
        VNRecognizedText *t = [ob topCandidates:1].firstObject;
        if (!t || t.string.length < 2) continue;
        [seen addObject:t.string];
        CGPoint c = Center(ob, shopROI);
        if (bottomTexts.count < 40) [bottomTexts addObject:@[t.string, @(c.x), @(c.y)]];
    }
    if (!even && _lastShop) bottomTexts = [_lastShop mutableCopy];   // khung không đọc shop: gửi lại lần trước
    else _lastShop = bottomTexts;
    VNRecognizeTextRequest *mid = nil;   // giữ tên biến cũ cho đoạn dưới
    (void)mid;

    // Vàng, cấp, shop chỉ có nghĩa khi đang trong trận (vừa thấy chữ vòng đấu).
    // Dấu hiệu chắc chắn đang trong trận: chữ vòng, hoặc nút "Mua XP" / "Đổi lại" (chỉ có trong trận).
    BOOL marker = NO;
    for (VNRecognizedTextObservation *ob in [levelObs arrayByAddingObjectsFromArray:goldObs]) {
        NSString *f = Fold([ob topCandidates:1].firstObject.string ?: @"");
        if ([f containsString:@"mua xp"] || [f containsString:@"buy xp"] || [f containsString:@"doi lai"] || [f containsString:@"reroll"] || [f containsString:@"refresh"]) marker = YES;
    }
    if (marker && !round) _roundSeenAt = CFAbsoluteTimeGetCurrent();
    BOOL inGame = round != nil || marker || (CFAbsoluteTimeGetCurrent() - _roundSeenAt < 20 && _roundSeenAt > 0);
    // Không đọc được gì ở các ô quen thuộc nhiều khung liền → có thể hình bị ngược, thử lật.
    if (!round && !marker && gold < 0) { if (++_miss >= 6) { _flip = !_flip; _miss = 0; } } else _miss = 0;
    if (slowTurn) { _listTexts = inGame ? lt : @[]; _midTexts = inGame ? mt : @[]; _traitTexts = inGame ? tt : @[]; }
    if (!inGame) { _listTexts = @[]; _midTexts = @[]; _traitTexts = @[]; }
    if (!inGame) { gold = -1; level = -1; [bottomTexts removeAllObjects]; _lastShop = @[]; }
    // Chỉ chấp nhận khi đọc giống nhau 2 lần liên tiếp (hoặc độ tin cậy rất cao) để tránh nhiễu.
    BOOL changed = NO;
    if (round) {
        if (roundConf >= 0.85 && ![round isEqualToString:_round]) { _round = round; _candRound = round; _roundHits = 2; changed = YES; }
        else if ([round isEqualToString:_candRound]) { if (++_roundHits >= 2 && ![round isEqualToString:_round]) { _round = round; changed = YES; } }
        else { _candRound = round; _roundHits = 1; }
    }
    // Đọc rõ (độ tin cậy cao) thì nhận ngay; không rõ thì chờ đọc giống nhau 2 lần.
    if (gold >= 0) {
        if (goldConf >= 0.8 && gold != _gold) { _gold = gold; _candGold = gold; _goldHits = 2; changed = YES; }
        else if (gold == _candGold) { if (++_goldHits >= 2 && gold != _gold) { _gold = gold; changed = YES; } }
        else { _candGold = gold; _goldHits = 1; }
    }
    if (level > 0) {
        if (levelConf >= 0.8 && level != _level) { _level = level; _candLevel = level; _levelHits = 2; changed = YES; }
        else if (level == _candLevel) { if (++_levelHits >= 2 && level != _level) { _level = level; changed = YES; } }
        else { _candLevel = level; _levelHits = 1; }
    }
    // Thắng / thua / hạng: chỉ nhận khi cả dòng chữ đúng là từ đó (tránh nhầm với chữ khác).
    NSRegularExpression *winRe = [NSRegularExpression regularExpressionWithPattern:@"^(chien thang|thang|victory|win)!?$" options:0 error:nil];
    NSRegularExpression *loseRe = [NSRegularExpression regularExpressionWithPattern:@"^(that bai|thua|defeat|lose)!?$" options:0 error:nil];
    NSRegularExpression *placeRe = [NSRegularExpression regularExpressionWithPattern:@"^(hang|top|thu hang|ve thu|place)\\s*#?\\s*([1-8])$" options:0 error:nil];
    for (VNRecognizedTextObservation *ob in midObs) {
        VNRecognizedText *t = [ob topCandidates:1].firstObject;
        if (!t || t.confidence < 0.4) continue;
        NSString *f = [Fold(t.string) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        [seen addObject:t.string];
        NSRange all = NSMakeRange(0, f.length);
        if (_round && ![_round isEqualToString:_resultRound]) {
            if ([winRe firstMatchInString:f options:0 range:all]) { _result = @"win"; _resultRound = _round; changed = YES; }
            else if ([loseRe firstMatchInString:f options:0 range:all]) { _result = @"lose"; _resultRound = _round; changed = YES; }
        }
        NSTextCheckingResult *pm = [placeRe firstMatchInString:f options:0 range:all];
        if (pm && _placement == 0 && _round && ![_round hasPrefix:@"1-"]) {
            _placement = [[f substringWithRange:[pm rangeAtIndex:2]] integerValue];
            changed = YES;
        }
    }
    if (_round && [_round hasPrefix:@"1-"]) _placement = 0;   // trận mới

    // Trạng thái: sảnh chờ / đang tìm trận / đã tìm thấy / đang tải vào trận / trong trận.
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (round) _roundSeenAt = now;
    NSMutableString *all = [NSMutableString string];
    for (NSString *x in seen) { [all appendString:@" "]; [all appendString:Fold(x)]; }
    NSString *ph = nil;
    BOOL (^has)(NSArray *) = ^BOOL(NSArray *keys) { for (NSString *k in keys) if ([all containsString:k]) return YES; return NO; };
    BOOL recentlyInMatch = (_roundSeenAt > 0 && now - _roundSeenAt < 25);
    if (recentlyInMatch || marker) ph = @"match";   // màn đi chợ / chọn lõi có thể che chữ vòng một lúc
    else if (has(@[@"chap nhan", @"accept", @"tu choi", @"decline", @"da tim thay", @"match found"])) ph = @"found";
    else if (has(@[@"dang tim", @"finding match", @"in queue", @"huy tim", @"thoi gian cho", @"estimated"])) ph = @"queue";
    else if (has(@[@"dang tai tran", @"loading", @"dang ket noi", @"connecting", @"dang vao tran"]) ||
             (!marker && [[NSRegularExpression regularExpressionWithPattern:@"\\d{1,3}\\s?%" options:0 error:nil] numberOfMatchesInString:all options:0 range:NSMakeRange(0, all.length)] >= 3)) ph = @"loading";
    else if (!recentlyInMatch && has(@[@"cham de", @"nhan de", @"tap to", @"touch to", @"dang cap nhat", @"cap nhat du lieu", @"updating", @"dang tai du lieu",
                   @"dang kiem tra", @"tai xuong", @"downloading", @"dang nhap", @"sign in", @"log in", @"dieu khoan", @"riot games", @"dang tai"])) ph = @"launch";
    else if (!recentlyInMatch && has(@[@"tim tran", @"find match", @"xep hang", @"ranked", @"sanh cho", @"lobby", @"moi ban", @"invite", @"che do", @"game mode"])) ph = @"lobby";
    if (ph) {
        if ([ph isEqualToString:_candPhase]) { if (++_phaseHits >= 2 && ![ph isEqualToString:_phase]) { _phase = ph; changed = YES; } }
        else { _candPhase = ph; _phaseHits = 1; }
        if ([ph isEqualToString:@"match"] && ![_phase isEqualToString:@"match"]) { _phase = ph; changed = YES; }
    }
    if (_phase && ![_phase isEqualToString:@"match"]) {
        // Ngoài trận: bỏ số cũ để app không hiểu nhầm là đang chơi.
        _round = nil; _candRound = nil; _roundHits = 0;
        if ([_phase isEqualToString:@"loading"] || [_phase isEqualToString:@"found"]) { _gold = _level = -1; _placement = 0; _result = nil; _resultRound = nil; }
    }
    [self send:[self stateMessageChanged:changed seen:seen]];
}


// Gói trạng thái đang giữ để gửi cho app (cả khi đang ở app khác: số cũ vẫn được giữ và gửi lại).
- (NSDictionary *)stateMessageChanged:(BOOL)changed seen:(NSArray *)seen {
    NSArray *bottomTexts = _lastShop ?: @[];
    NSMutableDictionary *msg = [NSMutableDictionary dictionaryWithDictionary:@{@"live": @YES, @"seen": [seen subarrayWithRange:NSMakeRange(0, MIN(seen.count, 14))]}];
    if (_phase) msg[@"phase"] = _phase;
    if (_round) msg[@"round"] = _round;
    if (_gold >= 0) msg[@"gold"] = @(_gold);
    if (_level > 0) msg[@"level"] = @(_level);
    if (_xpNeed > 0) { msg[@"xp"] = @(_xpCur); msg[@"xpNeed"] = @(_xpNeed); }
    if (_result && _resultRound) { msg[@"result"] = _result; msg[@"resultRound"] = _resultRound; }
    if (_placement > 0) msg[@"placement"] = @(_placement);
    msg[@"bottom"] = bottomTexts;
    msg[@"list"] = _listTexts ?: @[];
    msg[@"mid"] = _midTexts ?: @[];
    msg[@"traits"] = _traitTexts ?: @[];
    if (_invDirty && _invJPEG && [_phase isEqualToString:@"match"]) msg[@"inv"] = _invJPEG;
    _invDirty = NO;
    msg[@"changed"] = @(changed);
    return msg;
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
        if (!err) {
            // gửi hết (socket không chặn có thể chỉ gửi được một phần)
            size_t off = 0;
            for (int tries = 0; off < d.length && tries < 200; tries++) {
                ssize_t n = send(s, (const char *)d.bytes + off, d.length - off, 0);
                if (n > 0) { off += (size_t)n; continue; }
                struct pollfd q = {s, POLLOUT, 0};
                if (poll(&q, 1, 100) <= 0) break;
            }
            // App trả lời chế độ hiệu năng: {"perf":0|1|2}
            struct pollfd rq = {s, POLLIN, 0};
            if (poll(&rq, 1, 60) == 1) {
                char rb[128] = {0};
                ssize_t n = recv(s, rb, sizeof rb - 1, 0);
                if (n > 0) {
                    NSDictionary *r = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:rb length:(NSUInteger)n] options:0 error:nil];
                    if ([r isKindOfClass:NSDictionary.class] && r[@"perf"]) _perf = MAX(0, MIN(2, [r[@"perf"] intValue]));
                }
            }
        }
    }
    close(s);
}
@end
