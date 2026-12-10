// Giao diện đội hình: ảnh tướng, sao, trang bị, danh sách chọn đội (lolchess.gg + MetaTFT).
#import <UIKit/UIKit.h>
#import "tft_meta_store.h"

NS_ASSUME_NONNULL_BEGIN

@interface TFTImageLoader : NSObject
+ (void)loadURL:(nullable NSString *)url into:(UIImageView *)imageView;
@end

// Thẻ đội hình: tên, tier, cách lên cấp, số liệu, ảnh tướng + trang bị.
@interface TFTCompCardView : UIView
@property (nonatomic) CGFloat fontSize;
@property (nonatomic) BOOL compact;          // YES: ẩn dòng chữ trang bị (dùng trong danh sách)
- (void)showComp:(nullable TFTMetaComp *)comp;
- (void)showPlaceholder:(NSString *)text;
- (void)layoutUnitsForCardWidth:(CGFloat)cardWidth;
@end

typedef void (^TFTCompPickHandler)(TFTMetaComp *_Nullable comp, int presetIndex);

@interface TFTCompListViewController : UITableViewController
- (instancetype)initWithFontSize:(CGFloat)fontSize selectedId:(nullable NSString *)selectedId onPick:(TFTCompPickHandler)onPick;
@end

NS_ASSUME_NONNULL_END
