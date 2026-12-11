#import "tft_pip_overlay.h"

#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>

// PiP chỉ hiện nội dung khi:
//  • AVSampleBufferDisplayLayer nằm trong cửa sổ, KHÔNG bị hidden và có kích thước thật;
//  • pixel buffer có IOSurface (nếu không, layer vẽ ra màn đen / trống);
//  • layer có controlTimebase chạy và mỗi khung có thời gian hợp lệ;
//  • chỉ gọi startPictureInPicture khi isPictureInPicturePossible == YES.
@interface TFTPiPOverlayController () <AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate>
@end

static void *kPossibleCtx = &kPossibleCtx;

@implementation TFTPiPOverlayController {
    __weak UIView *_hostView;
    __weak TFTLiveHUDView *_hudView;
    UIView *_layerHost;
    AVSampleBufferDisplayLayer *_displayLayer;
    CMTimebaseRef _timebase;
    AVPictureInPictureController *_pip;
    NSTimer *_heartbeat;
    CGSize _renderSize;
    BOOL _pendingStart;
    BOOL _observing;
}

- (instancetype)initWithHostView:(UIView *)hostView hudView:(TFTLiveHUDView *)hudView {
    if ((self = [super init])) {
        _hostView = hostView;
        _hudView = hudView;
        _renderSize = CGSizeMake(880, 740);

        // Layer phải "nhìn thấy được" với hệ thống: đặt nó trong thẻ HUD, phía sau một lớp phủ cùng màu.
        _layerHost = [[UIView alloc] initWithFrame:hudView.bounds];
        _layerHost.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _layerHost.userInteractionEnabled = NO;
        [hudView insertSubview:_layerHost atIndex:0];

        _displayLayer = [AVSampleBufferDisplayLayer new];
        _displayLayer.frame = _layerHost.bounds;
        _displayLayer.videoGravity = AVLayerVideoGravityResizeAspect;
        [_layerHost.layer addSublayer:_displayLayer];

        CMTimebaseCreateWithSourceClock(kCFAllocatorDefault, CMClockGetHostTimeClock(), &_timebase);
        if (_timebase) {
            CMTimebaseSetTime(_timebase, kCMTimeZero);
            CMTimebaseSetRate(_timebase, 1.0);
            _displayLayer.controlTimebase = _timebase;
        }

        if ([AVPictureInPictureController isPictureInPictureSupported]) {
            AVPictureInPictureControllerContentSource *src =
                [[AVPictureInPictureControllerContentSource alloc] initWithSampleBufferDisplayLayer:_displayLayer
                                                                                    playbackDelegate:self];
            _pip = [[AVPictureInPictureController alloc] initWithContentSource:src];
            _pip.delegate = self;
            _pip.requiresLinearPlayback = YES;  // ẩn nút tua: HUD luôn theo ván thật, không tua cấp
            _pip.canStartPictureInPictureAutomaticallyFromInline = YES;
            // Ẩn mọi nút trên HUD (cả nút X đóng): chỉ thu nhỏ / phóng to / vuốt vào mép màn hình.
            // Tắt hẳn bằng nút "Tắt HUD nổi" trong app. (Tuỳ chọn ẩn của iOS, app cài ngoài nên dùng được.)
            @try { [_pip setValue:@2 forKey:@"controlsStyle"]; } @catch (NSException *e) { (void)e; }
            [_pip addObserver:self forKeyPath:@"pictureInPicturePossible" options:NSKeyValueObservingOptionNew context:kPossibleCtx];
            _observing = YES;
        }
        [self refreshFrame];
    }
    return self;
}

- (void)dealloc {
    if (_observing) [_pip removeObserver:self forKeyPath:@"pictureInPicturePossible" context:kPossibleCtx];
    [_heartbeat invalidate];
    [_displayLayer removeFromSuperlayer];
    if (_timebase) CFRelease(_timebase);
}

- (void)layoutLayer {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _displayLayer.frame = _layerHost.bounds;
    [CATransaction commit];
}

- (BOOL)isSupported {
    return _pip != nil && [AVPictureInPictureController isPictureInPictureSupported];
}

- (BOOL)isActive {
    return _pip.isPictureInPictureActive;
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context != kPossibleCtx) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_pendingStart && self->_pip.isPictureInPicturePossible) {
            self->_pendingStart = NO;
            [self->_pip startPictureInPicture];
        }
    });
}

- (BOOL)startPiPWithError:(NSError * _Nullable * _Nullable)error {
    if (!self.isSupported) {
        if (error) {
            *error = [NSError errorWithDomain:@"TFTCoachPiP" code:1
                                     userInfo:@{NSLocalizedDescriptionKey: @"Máy này không hỗ trợ Picture-in-Picture."}];
        }
        return NO;
    }

    // Phát "âm thanh" im lặng cùng game để PiP sống khi chuyển app, không tắt tiếng game.
    AVAudioSession *session = AVAudioSession.sharedInstance;
    [session setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeMoviePlayback
                 options:AVAudioSessionCategoryOptionMixWithOthers error:nil];
    [session setActive:YES error:nil];

    [self layoutLayer];
    [self refreshFrame];
    [_pip invalidatePlaybackState];

    [_heartbeat invalidate];
    __weak typeof(self) weakSelf = self;
    _heartbeat = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t) {
        (void)t;
        [weakSelf refreshFrame];
    }];
    [[NSRunLoop mainRunLoop] addTimer:_heartbeat forMode:NSRunLoopCommonModes];

    if (_pip.isPictureInPicturePossible) {
        [_pip startPictureInPicture];
    } else {
        _pendingStart = YES;  // sẽ bật ngay khi hệ thống báo sẵn sàng
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (self->_pendingStart) {
                self->_pendingStart = NO;
                if (self.onError) self.onError(@"PiP chưa sẵn sàng. Mở Cài đặt › Cài đặt chung › Hình trong hình và bật “Tự động bắt đầu”, rồi thử lại.");
            }
        });
    }
    return YES;
}

- (void)stopPiP {
    _pendingStart = NO;
    [_heartbeat invalidate];
    _heartbeat = nil;
    if (_pip.isPictureInPictureActive) [_pip stopPictureInPicture];
}

- (void)refreshFrame {
    TFTLiveHUDView *hud = _hudView;
    if (!hud || !_displayLayer) return;
    if (!CGRectEqualToRect(_displayLayer.frame, _layerHost.bounds)) [self layoutLayer];

    UIImage *img = [hud renderImageWithSize:_renderSize pip:YES];
    CGImageRef cgImg = img.CGImage;
    if (!cgImg) return;
    size_t w = CGImageGetWidth(cgImg), h = CGImageGetHeight(cgImg);
    if (w == 0 || h == 0) return;

    NSDictionary *attrs = @{
        (id)kCVPixelBufferCGImageCompatibilityKey: @YES,
        (id)kCVPixelBufferCGBitmapContextCompatibilityKey: @YES,
        (id)kCVPixelBufferIOSurfacePropertiesKey: @{},
    };
    CVPixelBufferRef px = NULL;
    if (CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA, (__bridge CFDictionaryRef)attrs, &px) != kCVReturnSuccess || !px) return;

    CVPixelBufferLockBaseAddress(px, 0);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(CVPixelBufferGetBaseAddress(px), w, h, 8, CVPixelBufferGetBytesPerRow(px), cs,
                                             kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    if (ctx) {
        CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), cgImg);
        CGContextRelease(ctx);
    }
    CGColorSpaceRelease(cs);
    CVPixelBufferUnlockBaseAddress(px, 0);

    CMVideoFormatDescriptionRef desc = NULL;
    if (CMVideoFormatDescriptionCreateForImageBuffer(kCFAllocatorDefault, px, &desc) != noErr || !desc) {
        CVPixelBufferRelease(px);
        return;
    }
    CMTime now = _timebase ? CMTimebaseGetTime(_timebase) : CMClockGetTime(CMClockGetHostTimeClock());
    CMSampleTimingInfo timing = { .duration = CMTimeMake(1, 1), .presentationTimeStamp = now, .decodeTimeStamp = kCMTimeInvalid };
    CMSampleBufferRef sb = NULL;
    OSStatus ss = CMSampleBufferCreateReadyWithImageBuffer(kCFAllocatorDefault, px, desc, &timing, &sb);
    CFRelease(desc);
    CVPixelBufferRelease(px);
    if (ss != noErr || !sb) return;

    CFArrayRef att = CMSampleBufferGetSampleAttachmentsArray(sb, true);
    if (att && CFArrayGetCount(att) > 0) {
        CFMutableDictionaryRef dict = (CFMutableDictionaryRef)CFArrayGetValueAtIndex(att, 0);
        CFDictionarySetValue(dict, kCMSampleAttachmentKey_DisplayImmediately, kCFBooleanTrue);
    }
    if (_displayLayer.status == AVQueuedSampleBufferRenderingStatusFailed) [_displayLayer flush];
    [_displayLayer enqueueSampleBuffer:sb];
    CFRelease(sb);
}

#pragma mark - AVPictureInPictureSampleBufferPlaybackDelegate

- (void)pictureInPictureController:(AVPictureInPictureController *)c setPlaying:(BOOL)playing {
    (void)c; (void)playing;
    [self refreshFrame];
}

- (CMTimeRange)pictureInPictureControllerTimeRangeForPlayback:(AVPictureInPictureController *)c {
    (void)c;
    // Khoảng thời gian hữu hạn để iOS hiện nút tua (dùng để đổi cấp).
    return CMTimeRangeMake(kCMTimeZero, CMTimeMake(24 * 3600, 1));
}

- (BOOL)pictureInPictureControllerIsPlaybackPaused:(AVPictureInPictureController *)c {
    (void)c;
    return NO;
}

- (void)pictureInPictureController:(AVPictureInPictureController *)c didTransitionToRenderSize:(CMVideoDimensions)size {
    (void)c;
    if (size.width >= 160 && size.height >= 90) {
        // Giữ ảnh nét: vẽ gấp đôi kích thước cửa sổ PiP.
        _renderSize = CGSizeMake(MIN(1100, MAX(600, size.width * 2)), MIN(925, MAX(500, size.height * 2)));
        [self refreshFrame];
    }
}

- (void)pictureInPictureController:(AVPictureInPictureController *)c skipByInterval:(CMTime)interval completionHandler:(void (^)(void))done {
    (void)c;
    if (self.onSkip) self.onSkip(CMTimeGetSeconds(interval) >= 0 ? 1 : -1);
    [self refreshFrame];
    if (done) done();
}

#pragma mark - AVPictureInPictureControllerDelegate

- (void)pictureInPictureController:(AVPictureInPictureController *)c restoreUserInterfaceForPictureInPictureStopWithCompletionHandler:(void (^)(BOOL))done {
    (void)c;
    if (self.onRestore) self.onRestore();
    done(YES);
}

- (void)pictureInPictureControllerDidStartPictureInPicture:(AVPictureInPictureController *)c {
    (void)c;
    [self refreshFrame];
    if (self.onStateChange) self.onStateChange(YES);
}

- (void)pictureInPictureController:(AVPictureInPictureController *)c failedToStartPictureInPictureWithError:(NSError *)error {
    (void)c;
    [_heartbeat invalidate];
    _heartbeat = nil;
    if (self.onError) self.onError([NSString stringWithFormat:@"Không bật được PiP: %@", error.localizedDescription]);
    if (self.onStateChange) self.onStateChange(NO);
}

- (void)pictureInPictureControllerDidStopPictureInPicture:(AVPictureInPictureController *)c {
    (void)c;
    [_heartbeat invalidate];
    _heartbeat = nil;
    if (self.onStateChange) self.onStateChange(NO);
}

@end
