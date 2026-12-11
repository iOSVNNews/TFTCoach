// Đánh dấu bản quyền iOSVN. Chuỗi được mã hoá trong file (không tìm được bằng công cụ tìm chữ),
// giải mã khi chạy và tự kiểm tra: bị sửa → TFTBrandOK() trả về NO.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
NSString *TFTBrand(void);        // "© iOSVN · TFT Coach"
NSString *TFTBrandShort(void);   // "iOSVN"
BOOL TFTBrandOK(void);
NS_ASSUME_NONNULL_END
