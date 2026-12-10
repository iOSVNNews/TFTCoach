#import <UIKit/UIKit.h>
#import "tft_coach_screen.h"

NS_ASSUME_NONNULL_BEGIN

// Picture-in-Picture floating HUD overlay using AVSampleBufferDisplayLayer + AVPictureInPictureController.
// Works on stock iOS 15+ without jailbreak so the HUD can float above the TFT game app.
@interface TFTPiPOverlayController : NSObject

@property (nonatomic, readonly) BOOL isSupported;
@property (nonatomic, readonly) BOOL isActive;
@property (nonatomic, copy, nullable) void (^onError)(NSString *message);
@property (nonatomic, copy, nullable) void (^onStateChange)(BOOL active);
@property (nonatomic, copy, nullable) void (^onSkip)(NSInteger direction);   // nút tua trong PiP: +1 / -1 cấp
@property (nonatomic, copy, nullable) void (^onRestore)(void);               // bấm nút phóng to trong PiP

- (instancetype)initWithHostView:(UIView *)hostView hudView:(TFTLiveHUDView *)hudView;
- (BOOL)startPiPWithError:(NSError * _Nullable * _Nullable)error;
- (void)stopPiP;
- (void)refreshFrame;

@end

NS_ASSUME_NONNULL_END
