// Tự build đội hình: chọn tướng, ghép trang bị (thường / Ánh Sáng / Tạo Tác / Ấn), lưu và theo đội.
// AI + HUD hướng dẫn theo đúng đội bạn tự build.
#import <UIKit/UIKit.h>
#import "tft_meta_store.h"

NS_ASSUME_NONNULL_BEGIN

@interface TFTCompBuilderViewController : UIViewController
- (instancetype)initWithComp:(nullable TFTMetaComp *)comp;   // nil = đội mới
@end

NS_ASSUME_NONNULL_END
