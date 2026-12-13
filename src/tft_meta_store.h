// Đội hình meta tự cập nhật từ lolchess.gg/meta và metatft.com/comps.
#import <Foundation/Foundation.h>
#import "tft_comp_advisor.h"
#import "tft_reference_state.h"

NS_ASSUME_NONNULL_BEGIN

extern NSString *const TFTMetaStoreDidUpdateNotification;
// Câu tiếng Anh (mẹo TFT Academy) → tiếng Việt nếu đã dịch và đang chọn tiếng Việt.
NSString *TFTTranslateText(NSString *en);
// Mẹo dạng "Stage 3: …" → "Giai đoạn 3: …" theo ngôn ngữ đang chọn.
NSString *TFTLocalizedTip(NSString *tip);

@class TFTMetaItem;
@interface TFTMetaItem : NSObject   // dùng cho cả trang bị và lõi (augment)
@property (nonatomic, copy) NSString *key;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *imageURL;
@property (nonatomic, copy) NSString *tier;     // lõi: S/A/B…
@property (nonatomic, copy) NSString *desc;     // lõi: mô tả ngắn
@property (nonatomic, copy) NSArray<TFTMetaItem *> *components;  // đồ thành phần (để đi chợ)
@property (nonatomic, copy) NSString *rarity;   // lõi: "Silver" / "Gold" / "Prismatic"
- (NSDictionary *)dictionary;
+ (instancetype)itemFromDictionary:(NSDictionary *)d;
@end

@interface TFTMetaUnit : NSObject
@property (nonatomic, copy) NSString *key;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *imageURL;
@property (nonatomic) NSInteger cost;
@property (nonatomic) NSInteger star;          // 0 = không rõ
@property (nonatomic) NSInteger pos;           // ô trên bàn 0…27 (0-6 hàng đầu, 21-27 hàng cuối), -1 = chưa có
@property (nonatomic, copy) NSString *role;    // "tank" / "fighter" / "assassin" / "carry" / ""
@property (nonatomic, copy) NSString *unlock;  // điều kiện mở khoá tướng (nếu có)
@property (nonatomic, copy) NSArray<TFTMetaItem *> *items;
- (NSDictionary *)dictionary;
+ (instancetype)unitFromDictionary:(NSDictionary *)d;
@end

@interface TFTMetaTrait : NSObject
@property (nonatomic, copy) NSString *key;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *style;     // bronze / silver / gold / chromatic / unique
@property (nonatomic) NSInteger count;
@property (nonatomic, copy) NSString *imageURL;
@end

@interface TFTMetaComp : NSObject
@property (nonatomic, copy) NSString *compId;   // "lolchess:<tên>", "metatft:<cluster>" hoặc "academy:<slug>"
@property (nonatomic, copy) NSString *source;   // "lolchess" / "MetaTFT" / "TFT Academy"
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *tier;     // S/A/B/C hoặc ""
@property (nonatomic, copy) NSString *levelling; // "Fast 8", "Reroll L6"...
@property (nonatomic, copy) NSString *tag;      // "HOT"...
@property (nonatomic) double avgPlace;          // 0 = không có
@property (nonatomic) double top4Rate;
@property (nonatomic) double winRate;
@property (nonatomic) double pickRate;
@property (nonatomic) NSInteger games;
@property (nonatomic) NSInteger cost;           // tổng vàng (lolchess)
@property (nonatomic, copy) NSArray<TFTMetaUnit *> *units;
@property (nonatomic, copy) NSArray<NSString *> *augments;
@property (nonatomic, copy) NSArray<NSString *> *augmentKeys;  // khoá gốc (lolchess)
@property (nonatomic, copy) NSArray<TFTMetaTrait *> *traits;   // tộc/hệ đang kích hoạt
@property (nonatomic, copy, nullable) NSDictionary<NSNumber *, NSArray<TFTMetaUnit *> *> *levelBoards;   // đội tự build: đội theo từng cấp
@property (nonatomic, copy, nullable) NSArray<NSString *> *tips;          // TFT Academy: mẹo theo giai đoạn ("Stage 2: …")
@property (nonatomic, copy, nullable) NSArray<TFTMetaUnit *> *earlyUnits; // TFT Academy: đội đầu trận
@property (nonatomic, copy, nullable) NSArray<TFTMetaItem *> *carousel;   // TFT Academy: đồ ưu tiên ở vòng đi chợ
@property (nonatomic, copy, nullable) NSString *difficulty;               // TFT Academy: EASY / MEDIUM / HARD
// Mẹo của giai đoạn đang chơi (vd round "3-2" → mẹo "Stage 3"), nil nếu không có.
- (nullable NSString *)tipForRound:(NSString *)round;

- (NSString *)carryName;
- (NSString *)unitsCSV;
- (NSString *)statsLine;
// Preset cho bộ tư vấn kinh tế (con trỏ sống cùng object).
- (const tft_comp_preset *)preset;
- (NSDictionary *)dictionary;
+ (nullable instancetype)compFromDictionary:(NSDictionary *)d;
@end

// Hướng dẫn theo cấp: đội ra sân từng cấp, vòng nên lên cấp, cấp roll chính, lõi gợi ý.
@interface TFTCompGuide : NSObject
@property (nonatomic, copy) NSString *compId;
@property (nonatomic, copy) NSString *note;     // nguồn dữ liệu
@property (nonatomic, copy) NSDictionary<NSNumber *, NSArray<TFTMetaUnit *> *> *boards;   // 4…10
@property (nonatomic, copy) NSDictionary<NSNumber *, NSString *> *timing;                 // cấp → "4-2"
@property (nonatomic) NSInteger rollLevel;
@property (nonatomic, copy) NSArray<TFTMetaItem *> *augments;
@property (nonatomic, strong) NSDate *fetched;
@property (nonatomic, copy) NSArray<TFTMetaItem *> *generalAugments;   // lõi mạnh chung theo bậc (bổ sung khi đội thiếu)
- (NSArray<TFTMetaUnit *> *)boardForLevel:(NSInteger)level;
@end

@interface TFTMetaStore : NSObject
@property (class, readonly) TFTMetaStore *shared;
@property (nonatomic, readonly) NSArray<TFTMetaComp *> *comps;
@property (nonatomic, readonly, nullable) NSDate *lastUpdated;
@property (nonatomic, readonly, copy) NSString *patchLabel;
@property (nonatomic, readonly) BOOL isRefreshing;
@property (nonatomic, readonly, copy) NSString *lastError;

- (void)refreshIfStale;  // tự cập nhật khi dữ liệu cũ hơn 3 giờ
- (void)refreshWithCompletion:(nullable void (^)(BOOL ok, NSString *message))completion;
- (nullable TFTMetaComp *)compWithId:(NSString *)compId;
- (NSString *)updatedAgoText;
// Library display only. An older cache may have no per-source timestamp.
- (nullable NSDate *)referenceDateForSource:(NSString *)source;
- (TFTReferenceAge)referenceAgeForSource:(NSString *)source;
- (BOOL)referenceRefreshFailedForSource:(NSString *)source;
- (NSString *)referencePatchForSource:(NSString *)source;
// Tải hướng dẫn theo cấp cho một đội (có bộ nhớ đệm). Luôn gọi done trên main thread, kể cả khi lỗi (trả bản ước lượng).
- (void)loadGuideForComp:(TFTMetaComp *)comp done:(void (^)(TFTCompGuide *guide))done;
// Bản ước lượng tức thì (không cần mạng) từ đội cuối.
- (TFTCompGuide *)fallbackGuideForComp:(TFTMetaComp *)comp;
// Mọi tướng của mùa (từ bảng tra MetaTFT): @[@{name, key, cost, image}] — dùng để dò tên trong shop.
- (NSArray<NSDictionary *> *)allChampions;
// Mọi lõi: @[@{name, key, rarity, tier}] (tier = hạng S/A/B… từ MetaTFT nếu có) — dùng để đọc thẻ lõi khi chọn.
- (NSArray<NSDictionary *> *)allAugments;
// Trang bị hoàn chỉnh theo nhóm: @{@"normal"|@"radiant"|@"artifact"|@"emblem": @[TFTMetaItem]}
- (NSDictionary<NSString *, NSArray<TFTMetaItem *> *> *)itemCatalog;
// Tải bảng tướng / trang bị / lõi (và bậc lõi) nếu chưa có. done gọi trên main thread.
- (void)ensureLookup:(void (^)(void))done;
// Đồ gợi ý cho tướng (từ lolchess.gg), dạng mã trang bị.
- (NSArray<NSString *> *)recommendedItemKeysForChampionName:(NSString *)name;
// Bậc lõi theo mã ảnh (vd "da_gildedsteel"): Silver / Gold / Prismatic, nil nếu chưa biết. Gọi được từ luồng nền.
- (nullable NSString *)augmentRarityForAPI:(NSString *)api;
// Mốc kích hoạt tộc/hệ: tên → @[@2, @4, @6…]
- (NSDictionary<NSString *, NSArray<NSNumber *> *> *)traitBreakpoints;
// Đội tự build (lưu trong máy).
- (NSArray<TFTMetaComp *> *)customComps;
- (void)saveCustomComp:(TFTMetaComp *)comp;
- (void)deleteCustomComp:(NSString *)compId;
// Dịch mẹo Academy sang tiếng Việt bằng AI trên mạng (nếu đang dùng).
- (void)translateTipsIfNeeded;
// Dịch ngay mẹo của một đội (khi mở trang đội): AI trên mạng nếu có, không thì dịch máy miễn phí.
- (void)translateTipsOfComp:(TFTMetaComp *)comp;
@end

NS_ASSUME_NONNULL_END
