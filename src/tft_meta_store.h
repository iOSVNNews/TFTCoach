// Đội hình meta tự cập nhật từ lolchess.gg/meta và metatft.com/comps.
#import <Foundation/Foundation.h>
#import "tft_comp_advisor.h"

NS_ASSUME_NONNULL_BEGIN

extern NSString *const TFTMetaStoreDidUpdateNotification;

@interface TFTMetaItem : NSObject
@property (nonatomic, copy) NSString *key;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *imageURL;
@end

@interface TFTMetaUnit : NSObject
@property (nonatomic, copy) NSString *key;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *imageURL;
@property (nonatomic) NSInteger cost;
@property (nonatomic) NSInteger star;          // 0 = không rõ
@property (nonatomic, copy) NSArray<TFTMetaItem *> *items;
@end

@interface TFTMetaComp : NSObject
@property (nonatomic, copy) NSString *compId;   // "lolchess:<tên>" hoặc "metatft:<cluster>"
@property (nonatomic, copy) NSString *source;   // "lolchess" / "MetaTFT"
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

- (NSString *)carryName;
- (NSString *)unitsCSV;
- (NSString *)statsLine;
// Preset cho bộ tư vấn kinh tế (con trỏ sống cùng object).
- (const tft_comp_preset *)preset;
- (NSDictionary *)dictionary;
+ (nullable instancetype)compFromDictionary:(NSDictionary *)d;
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
@end

NS_ASSUME_NONNULL_END
