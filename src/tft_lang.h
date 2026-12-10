// Song ngữ Việt / Anh. Mặc định theo ngôn ngữ máy; đổi bằng nút VI/EN.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *const TFTLanguageChangedNotification;

BOOL TFTIsEnglish(void);
void TFTSetEnglish(BOOL english);
// Chọn chuỗi theo ngôn ngữ hiện tại.
NSString *TFTL(NSString *vi, NSString *en);
// "vi" / "en"
NSString *TFTLangCode(void);

NS_ASSUME_NONNULL_END
