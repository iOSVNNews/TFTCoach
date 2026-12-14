// Nhận diện trang bị bằng hình: so từng ô ở hàng đồ bên trái với bộ icon chuẩn của MetaTFT.
#import <UIKit/UIKit.h>
#import "tft_meta_store.h"

NS_ASSUME_NONNULL_BEGIN

@interface TFTItemVision : NSObject
+ (instancetype)shared;
// Tải icon + dựng mẫu so sánh (chạy nền, gọi lại được nhiều lần).
- (void)prepare;
@property (nonatomic, readonly) BOOL ready;
// Ảnh hàng đồ (vùng x 0.050–0.155, y từ trên 0.10–0.74 của màn hình). Trả về các món nhận ra: @[@{item, group, col, row}]
- (NSArray<NSDictionary *> *)recognizeBench:(UIImage *)bench;
// Giải mã JPEG và nhận diện trên hàng đợi nền (không chặn Main Thread).
- (void)recognizeBenchData:(NSData *)jpegData completion:(void (^)(NSArray<NSDictionary *> *items))done;
@end

NS_ASSUME_NONNULL_END
