#import <UIKit/UIKit.h>
#import "tft_hud_overlay.h"

NS_ASSUME_NONNULL_BEGIN

// Picture-in-Picture floating HUD overlay using AVSampleBufferDisplayLayer + AVPictureInPictureController.
// Works on stock iOS 15+ without jailbreak so the HUD can float above the TFT game app.
@interface TFTPiPOverlayController : NSObject

@property (nonatomic, readonly) BOOL isSupported;
@property (nonatomic, readonly) BOOL isActive;
@property (nonatomic, copy, nullable) void (^onError)(NSString *message);
@property (nonatomic, copy, nullable) void (^onStateChange)(BOOL active);

- (instancetype)initWithHostView:(UIView *)hostView hudView:(TFTCoachHUDView *)hudView;
- (BOOL)startPiPWithError:(NSError * _Nullable * _Nullable)error;
- (void)stopPiP;
- (void)refreshFrame;

@end

NS_ASSUME_NONNULL_END
