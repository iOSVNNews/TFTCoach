#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// Compact translucent dark HUD card matching the in-game TFT overlay style.
@interface TFTCoachHUDView : UIView

@property (nonatomic, copy) NSString *hudText;
@property (nonatomic, assign) CGFloat hudFontSize;

+ (NSAttributedString *)styledHUDFromText:(NSString *)hudText fontSize:(CGFloat)fontSize;
- (void)updateWithHUDText:(NSString *)hudText;
- (UIImage *)renderHUDImageWithSize:(CGSize)size;

@end

NS_ASSUME_NONNULL_END
