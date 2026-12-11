// HUD gọn có ảnh tướng theo cấp, màn hình chi tiết đội (kiểu lolchess.gg), nút nổi.
#import <UIKit/UIKit.h>
#import "tft_meta_store.h"

NS_ASSUME_NONNULL_BEGIN

extern NSString *const TFTFollowCompNotification;    // object: TFTMetaComp — người dùng bấm "Theo đội này"
extern NSString *const TFTLevelChangedNotification;  // userInfo @"level": NSNumber — đổi cấp đang xem

// Do màn hình chính gán: chạy model AI trong máy. update(text, done) gọi trên main thread.
extern void (^_Nullable TFTGlobalAskAI)(NSString *prompt, void (^update)(NSString *text, BOOL done));
extern NSInteger TFTGlobalCurrentLevel;     // cấp đang dùng cho HUD
extern NSString *_Nullable TFTGlobalStateText;  // trạng thái ván ngắn (vòng, vàng, máu) cho AI
extern NSString *_Nullable TFTGlobalInputText;  // toàn bộ khung nhập (shop, trên sàn, hàng chờ)

// Nội dung HUD.
@interface TFTHUDModel : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *tier;
@property (nonatomic, copy) NSString *levelText;
@property (nonatomic, copy) NSString *alert;
@property (nonatomic, strong) UIColor *alertColor;
@property (nonatomic, copy) NSArray<TFTMetaUnit *> *units;
@property (nonatomic, copy) NSString *decision;
@property (nonatomic, copy) NSString *metaLine;
@property (nonatomic, copy) NSString *footer;
// Ván thật (từ Live / bảng Ván của bạn)
@property (nonatomic, copy, nullable) NSString *round;   // "3-2"
@property (nonatomic) NSInteger gold;                    // -1 = chưa biết
@property (nonatomic) NSInteger level;                   // cấp thật
@property (nonatomic) NSInteger previewLevel;            // 0 = không xem cấp khác
@property (nonatomic) BOOL live;
@property (nonatomic, copy, nullable) NSString *phaseText;
@property (nonatomic) NSInteger place, alive, hp;   // hạng hiện tại / số người còn lại / máu (0 hoặc -1 = chưa biết)   // "Sảnh chờ", "Đang tìm trận"…
@end

// Thẻ HUD vẽ tay (giống hệt khung PiP). Dùng làm nguồn cho Picture-in-Picture.
@interface TFTLiveHUDView : UIView
@property (nonatomic, strong) TFTHUDModel *model;
@property (nonatomic, copy, nullable) void (^onImagesLoaded)(void);
- (UIImage *)renderImageWithSize:(CGSize)size pip:(BOOL)pip;
@end

// Màn hình chi tiết đội: tab cấp Lv5–10, đội ra sân, cách đánh, lõi, trang bị, hỏi AI.
@interface TFTCompDetailViewController : UIViewController
- (instancetype)initWithComp:(TFTMetaComp *)comp fontSize:(CGFloat)fontSize level:(NSInteger)level;
@end

// Bàn cờ lục giác 4×7: vẽ tướng đúng ô (u.pos), ảnh, sao, trang bị.
void TFTDrawHexBoard(NSArray<TFTMetaUnit *> *units, CGRect rect);
CGSize TFTHexBoardSizeForWidth(CGFloat width);

@interface TFTHexBoardView : UIView
@property (nonatomic, copy) NSArray<TFTMetaUnit *> *units;
@end

// Gợi ý theo meta từ khung nhập (shop, trên sàn, hàng chờ): mua / bán / lên sân / đồ.
NSArray<NSString *> *TFTMetaAdvice(TFTMetaComp *_Nullable comp, TFTCompGuide *_Nullable guide, NSInteger level, NSString *stateText);

// Đi chợ (băng chuyền): đồ thành phần cần nhất cho đội, kèm số lượng và tướng dùng.
@interface TFTCarouselPick : NSObject
@property (nonatomic, strong) TFTMetaItem *component;
@property (nonatomic) NSInteger count;
@property (nonatomic, copy) NSString *forUnits;
@end
NSArray<TFTCarouselPick *> *TFTCarouselPriority(TFTMetaComp *comp);
// Vòng đi chợ (2-4, 3-4, 4-4…)?
BOOL TFTIsCarouselRound(NSString *_Nullable round);
// "Lấy Kiếm B.F (cho Jinx) › Cung Gỗ › …" và tướng nên bắt.
NSString *TFTCarouselItemsLine(TFTMetaComp *comp, NSUInteger maxN);
NSString *TFTCarouselUnitsLine(TFTMetaComp *comp);

// Lộ trình theo vòng: @[@{@"round": @"2-1", @"text": @"…", @"kind": @"augment|level|roll|carousel|tip"}]
NSArray<NSDictionary<NSString *, NSString *> *> *TFTRoundPlan(TFTMetaComp *comp, TFTCompGuide *_Nullable guide);
// Mốc kế tiếp (hoặc đang diễn ra) so với vòng hiện tại.
NSDictionary<NSString *, NSString *> *_Nullable TFTNextRoundStep(TFTMetaComp *comp, TFTCompGuide *_Nullable guide, int stage, int round);

// Gợi ý cách đánh theo cấp (luật cố định, không cần AI).
NSString *TFTLevelTips(TFTMetaComp *comp, TFTCompGuide *guide, NSInteger level);
// Câu hỏi gửi AI cho một cấp.
NSString *TFTLevelPrompt(TFTMetaComp *comp, TFTCompGuide *guide, NSInteger level);

// Bảng nhập nhanh ván đấu: vòng, cấp, vàng, máu + chạm ảnh tướng để đánh dấu Trên sàn / Hàng chờ / Shop.
@interface TFTGameStatePanel : UIView
@property (nonatomic, copy, nullable) void (^onChange)(void);
@property (nonatomic) NSInteger stageIndex;   // vị trí trong danh sách vòng
@property (nonatomic) NSInteger level, gold, hp;
- (void)setUnits:(NSArray<TFTMetaUnit *> *)units;     // tướng của đội đang theo (để chạm chọn)
- (NSString *)round;                                   // "4-2"
- (NSString *)stateTextWithComp:(nullable TFTMetaComp *)comp;  // văn bản theo mẫu cho AI + bộ tư vấn
- (void)save;
// Cập nhật từ Live đọc màn hình (nil / -1 = giữ nguyên). Trả về YES nếu có thay đổi.
- (BOOL)applyScreenRound:(nullable NSString *)round gold:(NSInteger)gold level:(NSInteger)level;
// Shop đọc từ Live (tên tướng). Trả về YES nếu có thay đổi.
- (BOOL)applyScreenShop:(NSArray<NSString *> *)names;
// Đang trong trận theo Live? Ngoài trận các ô vòng/cấp/vàng hiện "—".
- (void)setLiveActive:(BOOL)on;
@end

// Nút tròn nổi, kéo được, tự bám mép màn hình.
@interface TFTFloatingBubble : UIView
@property (nonatomic, copy, nullable) void (^onTap)(void);
- (void)attachToWindow:(UIWindow *)window;
@end

NS_ASSUME_NONNULL_END
