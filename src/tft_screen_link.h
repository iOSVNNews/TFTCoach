// Nhận kết quả đọc màn hình từ TFTScreenReader.appex (Live) qua 127.0.0.1.
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// userInfo: live (BOOL), round ("3-2"), gold, level, seen (chữ đọc được), changed
extern NSString *const TFTScreenStateNotification;

@interface TFTScreenLink : NSObject
+ (instancetype)shared;
- (void)start;
@property (nonatomic, readonly) BOOL live;
@property (nonatomic, readonly, nullable) NSDictionary *lastState;
@property (nonatomic, readonly) CFAbsoluteTime lastTime;
@end

// Nút "Bắt đầu Live" (mở bảng phát màn hình của iOS, chọn sẵn TFT Coach Live) + dòng trạng thái.
@interface TFTLiveReaderView : UIView
@end

NS_ASSUME_NONNULL_END
