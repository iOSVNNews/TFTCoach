#import "tft_pip_overlay.h"

#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>

@interface TFTPiPOverlayController () <AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate>
@end

@implementation TFTPiPOverlayController {
    __weak UIView *_hostView;
    __weak TFTCoachHUDView *_hudView;
    AVSampleBufferDisplayLayer *_displayLayer;
    AVPictureInPictureController *_pip;
    NSTimer *_heartbeat;
    CGSize _renderSize;
}

- (instancetype)initWithHostView:(UIView *)hostView hudView:(TFTCoachHUDView *)hudView {
    if ((self = [super init])) {
        _hostView = hostView;
        _hudView = hudView;
        _renderSize = CGSizeMake(640, 340);

        _displayLayer = [AVSampleBufferDisplayLayer new];
        _displayLayer.frame = CGRectMake(0, 0, 16, 9);
        _displayLayer.videoGravity = AVLayerVideoGravityResizeAspect;
        _displayLayer.hidden = YES;
        [hostView.layer addSublayer:_displayLayer];

        if ([AVPictureInPictureController isPictureInPictureSupported]) {
            AVPictureInPictureControllerContentSource *src =
                [[AVPictureInPictureControllerContentSource alloc] initWithSampleBufferDisplayLayer:_displayLayer
                                                                                    playbackDelegate:self];
            _pip = [[AVPictureInPictureController alloc] initWithContentSource:src];
            _pip.delegate = self;
            _pip.canStartPictureInPictureAutomaticallyFromInline = YES;
        }
    }
    return self;
}

- (void)dealloc {
    [_heartbeat invalidate];
    [_displayLayer removeFromSuperlayer];
}

- (BOOL)isSupported {
    return _pip != nil && [AVPictureInPictureController isPictureInPictureSupported];
}

- (BOOL)isActive {
    return _pip.isPictureInPictureActive;
}

- (BOOL)startPiPWithError:(NSError * _Nullable * _Nullable)error {
    if (!self.isSupported) {
        if (error) {
            *error = [NSError errorWithDomain:@"TFTCoachPiP"
                                         code:1
                                     userInfo:@{NSLocalizedDescriptionKey: @"Thiết bị không hỗ trợ Picture-in-Picture."}];
        }
        return NO;
    }

    // Mix silently with TFT game audio so PiP stays alive in background without muting the game.
    AVAudioSession *session = AVAudioSession.sharedInstance;
    [session setCategory:AVAudioSessionCategoryPlayback
             withOptions:AVAudioSessionCategoryOptionMixWithOthers
                   error:error];
    [session setActive:YES error:error];

    [self refreshFrame];
    [_pip startPictureInPicture];

    [_heartbeat invalidate];
    __weak typeof(self) weakSelf = self;
    _heartbeat = [NSTimer scheduledTimerWithTimeInterval:2.0 repeats:YES block:^(NSTimer *t) {
        (void)t;
        [weakSelf refreshFrame];
    }];
    return YES;
}

- (void)stopPiP {
    [_heartbeat invalidate];
    _heartbeat = nil;
    if (_pip.isPictureInPictureActive) {
        [_pip stopPictureInPicture];
    }
}

- (void)refreshFrame {
    TFTCoachHUDView *hud = _hudView;
    if (!hud || !_displayLayer) return;

    UIImage *img = [hud renderHUDImageWithSize:_renderSize];
    CGImageRef cgImg = img.CGImage;
    if (!cgImg) return;

    size_t w = CGImageGetWidth(cgImg);
    size_t h = CGImageGetHeight(cgImg);
    if (w == 0 || h == 0) return;

    NSDictionary *attrs = @{
        (id)kCVPixelBufferCGImageCompatibilityKey: @YES,
        (id)kCVPixelBufferCGBitmapContextCompatibilityKey: @YES,
    };
    CVPixelBufferRef px = NULL;
    CVReturn cr = CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA, (__bridge CFDictionaryRef)attrs, &px);
    if (cr != kCVReturnSuccess || !px) return;

    CVPixelBufferLockBaseAddress(px, 0);
    void *data = CVPixelBufferGetBaseAddress(px);
    size_t bpr = CVPixelBufferGetBytesPerRow(px);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(data, w, h, 8, bpr, cs,
                                             kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    if (ctx) {
        CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), cgImg);
        CGContextRelease(ctx);
    }
    CGColorSpaceRelease(cs);
    CVPixelBufferUnlockBaseAddress(px, 0);

    CMVideoFormatDescriptionRef desc = NULL;
    OSStatus fs = CMVideoFormatDescriptionCreateForImageBuffer(kCFAllocatorDefault, px, &desc);
    if (fs != noErr || !desc) {
        CVPixelBufferRelease(px);
        return;
    }

    CMSampleTimingInfo timing = {
        .duration = CMTimeMake(2, 1),
        .presentationTimeStamp = CMClockGetTime(CMClockGetHostTimeClock()),
        .decodeTimeStamp = kCMTimeInvalid,
    };
    CMSampleBufferRef sb = NULL;
    OSStatus ss = CMSampleBufferCreateReadyWithImageBuffer(kCFAllocatorDefault, px, desc, &timing, &sb);
    CFRelease(desc);
    CVPixelBufferRelease(px);
    if (ss != noErr || !sb) return;

    CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sb, true);
    if (attachments && CFArrayGetCount(attachments) > 0) {
        CFMutableDictionaryRef dict = (CFMutableDictionaryRef)CFArrayGetValueAtIndex(attachments, 0);
        CFDictionarySetValue(dict, kCMSampleAttachmentKey_DisplayImmediately, kCFBooleanTrue);
    }

    if (_displayLayer.status == AVQueuedSampleBufferRenderingStatusFailed) {
        [_displayLayer flush];
    }
    [_displayLayer enqueueSampleBuffer:sb];
    CFRelease(sb);
}

#pragma mark - AVPictureInPictureSampleBufferPlaybackDelegate

- (void)pictureInPictureController:(AVPictureInPictureController *)pictureInPictureController setPlaying:(BOOL)playing {
    (void)pictureInPictureController; (void)playing;
    [self refreshFrame];
}

- (CMTimeRange)pictureInPictureControllerTimeRangeForPlayback:(AVPictureInPictureController *)pictureInPictureController {
    (void)pictureInPictureController;
    return CMTimeRangeMake(kCMTimeZero, CMTimeMake(3600, 1));
}

- (BOOL)pictureInPictureControllerIsPlaybackPaused:(AVPictureInPictureController *)pictureInPictureController {
    (void)pictureInPictureController;
    return NO;
}

- (void)pictureInPictureController:(AVPictureInPictureController *)pictureInPictureController
         didTransitionToRenderSize:(CMVideoDimensions)newRenderSize {
    (void)pictureInPictureController;
    if (newRenderSize.width >= 120 && newRenderSize.height >= 60) {
        _renderSize = CGSizeMake((CGFloat)newRenderSize.width, (CGFloat)newRenderSize.height);
        [self refreshFrame];
    }
}

- (void)pictureInPictureController:(AVPictureInPictureController *)pictureInPictureController
                    skipByInterval:(CMTime)skipInterval
                 completionHandler:(void (^)(void))completionHandler {
    (void)pictureInPictureController; (void)skipInterval;
    [self refreshFrame];
    if (completionHandler) completionHandler();
}

#pragma mark - AVPictureInPictureControllerDelegate

- (void)pictureInPictureControllerDidStopPictureInPicture:(AVPictureInPictureController *)pictureInPictureController {
    (void)pictureInPictureController;
    [_heartbeat invalidate];
    _heartbeat = nil;
}

@end
