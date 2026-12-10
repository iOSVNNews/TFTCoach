// Giao diện đội hình: ảnh tướng, sao, trang bị, danh sách chọn đội (lolchess.gg + MetaTFT).
#import <UIKit/UIKit.h>
#import "tft_meta_store.h"

NS_ASSUME_NONNULL_BEGIN

extern NSString *const TFTImageLoaderDidLoadNotification;

@interface TFTImageLoader : NSObject
+ (void)loadURL:(nullable NSString *)url into:(UIImageView *)imageView;
// Ảnh đã có sẵn (bộ nhớ/ổ đĩa); nếu chưa có thì bắt đầu tải và trả nil.
+ (nullable UIImage *)cachedImageForURL:(nullable NSString *)url;
@end

// Lưới ảnh tướng (sao, viền theo giá, trang bị, tên), tự tính chiều cao.
@interface TFTUnitsGridView : UIView
@property (nonatomic) CGFloat fontSize;
@property (nonatomic) CGFloat maxSide;
@property (nonatomic, copy) NSArray<TFTMetaUnit *> *units;
@property (nonatomic, copy, nullable) NSSet<NSString *> *highlightNames;  // tướng mới thêm ở cấp này
@end

UIColor *TFTCostColor(NSInteger cost);
UIFont *TFTRoundedFont(CGFloat size, UIFontWeight weight);
UIColor *TFTTierColor(NSString *tier);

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
// Chế độ xem như lolchess.gg: chạm đội để mở trang chi tiết.
- (instancetype)initBrowseWithFontSize:(CGFloat)fontSize;
- (void)setFontSize:(CGFloat)fontSize;
@end

NS_ASSUME_NONNULL_END
