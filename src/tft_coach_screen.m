#import "tft_coach_screen.h"
#import "tft_brand.h"
#import "tft_comp_views.h"
#import "tft_lang.h"

NSString *const TFTFollowCompNotification = @"TFTFollowCompNotification";
NSString *const TFTLevelChangedNotification = @"TFTLevelChangedNotification";
void (^TFTGlobalAskAI)(NSString *, void (^)(NSString *, BOOL)) = nil;
NSInteger TFTGlobalCurrentLevel = 0;
NSString *TFTGlobalStateText = nil;
NSString *TFTGlobalInputText = nil;

#pragma mark - Tips

static NSString *Names(NSArray<TFTMetaUnit *> *units) {
    NSMutableArray *n = [NSMutableArray array];
    for (TFTMetaUnit *u in units) [n addObject:u.name];
    return [n componentsJoinedByString:@", "];
}

static NSArray<TFTMetaUnit *> *Carries(TFTMetaComp *comp) {
    NSMutableArray *c = [NSMutableArray array];
    for (TFTMetaUnit *u in comp.units) if (u.items.count >= 2) [c addObject:u];
    [c sortUsingComparator:^NSComparisonResult(TFTMetaUnit *a, TFTMetaUnit *b) {
        return a.cost > b.cost ? NSOrderedAscending : (a.cost < b.cost ? NSOrderedDescending : NSOrderedSame);
    }];
    return c;
}

static NSString *CarouselText(TFTMetaComp *comp, NSUInteger maxN);

static NSString *ItemNames(TFTMetaUnit *u) {
    NSMutableArray *n = [NSMutableArray array];
    for (TFTMetaItem *i in u.items) [n addObject:i.name];
    return [n componentsJoinedByString:@", "];
}

NSString *TFTLevelTips(TFTMetaComp *comp, TFTCompGuide *guide, NSInteger L) {
    NSMutableArray<NSString *> *t = [NSMutableArray array];
    NSInteger R = guide.rollLevel ?: 8;
    NSString *when = guide.timing[@(L)];
    NSArray *board = [guide boardForLevel:L];
    NSArray *prev = [guide boardForLevel:L - 1];
    NSMutableSet *prevNames = [NSMutableSet set];
    for (TFTMetaUnit *u in prev) [prevNames addObject:u.name];
    NSMutableArray *added = [NSMutableArray array];
    for (TFTMetaUnit *u in board) if (![prevNames containsObject:u.name]) [added addObject:u.name];
    NSArray *carries = Carries(comp);
    TFTMetaUnit *carry = carries.firstObject;
    BOOL reroll = R <= 7;

    if (when.length) [t addObject:[NSString stringWithFormat:TFTL(@"⏱ Lên Lv%ld ở vòng %@.", @"⏱ Hit Lv%ld at stage %@."), (long)L, when]];
    if (board.count) [t addObject:[NSString stringWithFormat:TFTL(@"🧩 Ra sân: %@.", @"🧩 Field: %@."), Names(board)]];
    if (added.count && L > 4) [t addObject:[NSString stringWithFormat:TFTL(@"➕ Thêm so với Lv%ld: %@.", @"➕ New vs Lv%ld: %@."), (long)L - 1, [added componentsJoinedByString:@", "]]];

    if (L < R) {
        if (reroll) {
            [t addObject:TFTL(@"💰 Giữ vàng lên 50, chưa roll. Giữ chuỗi thắng/thua để có lãi.",
                              @"💰 Save to 50 gold, don't roll yet. Keep a win/loss streak for bonus gold.")];
        } else {
            [t addObject:[NSString stringWithFormat:TFTL(@"💰 Giữ vàng lấy lãi, chỉ mua tướng nâng 2★. Lên cấp đúng nhịp, để dành vàng cho roll ở Lv%ld.",
                                                         @"💰 Save for interest, only buy pairs for 2★. Level on curve and keep gold for the Lv%ld roll."), (long)R]];
        }
        if (carry) [t addObject:[NSString stringWithFormat:TFTL(@"🛡 Ghép sớm đồ của %@ (%@), tạm đưa cho tướng đang đứng sân.",
                                                                 @"🛡 Slam %@'s items early (%@) on whoever is on board now."), carry.name, ItemNames(carry)]];
    } else if (L == R) {
        if (reroll) {
            NSMutableArray *threes = [NSMutableArray array];
            for (TFTMetaUnit *u in comp.units) if (u.star >= 3) [threes addObject:u.name];
            [t addObject:[NSString stringWithFormat:TFTL(@"🔥 CẤP ROLL CHÍNH: slow roll phần vàng trên 50 để tìm 3★ %@.",
                                                         @"🔥 MAIN ROLL LEVEL: slow roll gold above 50 to 3★ %@."),
                          threes.count ? [threes componentsJoinedByString:@", "] : (carry.name ?: @"carry")]];
        } else {
            [t addObject:[NSString stringWithFormat:TFTL(@"🔥 CẤP ROLL CHÍNH: roll xuống ~20-30 vàng để có %@ 2★ và tuyến trước 2★, rồi tích lại vàng.",
                                                         @"🔥 MAIN ROLL LEVEL: roll down to ~20-30 gold for 2★ %@ and a 2★ frontline, then rebuild gold."),
                          carry.name ?: @"carry"]];
        }
        if (carry) [t addObject:[NSString stringWithFormat:TFTL(@"⚔️ Đồ hoàn chỉnh cho %@: %@.", @"⚔️ Full build on %@: %@."), carry.name, ItemNames(carry)]];
    } else {
        if (L >= 10) {
            [t addObject:TFTL(@"👑 Chỉ lên Lv10 khi dư vàng và máu cao; tìm tướng 5 vàng 2★ hoặc thêm Ấn để mở tộc.",
                              @"👑 Only go Lv10 with spare gold and healthy HP; look for 2★ 5-costs or add an emblem.")];
        } else if (L == 9) {
            [t addObject:TFTL(@"⬆️ Đội đã ổn: lên Lv9 khi có ~50 vàng, roll tìm tướng 5 vàng và nâng tuyến trước.",
                              @"⬆️ Board is stable: go Lv9 around 50 gold, roll for 5-costs and upgrade the frontline.")];
        } else {
            [t addObject:TFTL(@"⬆️ Sau khi roll xong: tích lại vàng, lên cấp tiếp để thêm tướng giá cao.",
                              @"⬆️ After rolling: rebuild gold and keep levelling to add higher-cost units.")];
        }
    }
    NSArray *front = nil;
    NSMutableArray *tanks = [NSMutableArray array];
    for (TFTMetaUnit *u in board) {
        for (TFTMetaItem *i in u.items) {
            NSString *k = i.key.lowercaseString;
            if ([k containsString:@"warmog"] || [k containsString:@"gargoyle"] || [k containsString:@"ironwill"] ||
                [k containsString:@"redemption"] || [k containsString:@"crownguard"] || [k containsString:@"bramble"] ||
                [k containsString:@"sunfire"] || [k containsString:@"evenshroud"] || [k containsString:@"spiritvisage"]) { [tanks addObject:u.name]; break; }
        }
    }
    front = tanks;
    if (front.count) [t addObject:[NSString stringWithFormat:TFTL(@"🧱 Hàng trước: %@.", @"🧱 Frontline: %@."), [front componentsJoinedByString:@", "]]];
    return [t componentsJoinedByString:@"\n"];
}

NSString *TFTLevelPrompt(TFTMetaComp *comp, TFTCompGuide *guide, NSInteger L) {
    NSMutableString *p = [NSMutableString string];
    TFTMetaUnit *carry = Carries(comp).firstObject;
    [p appendFormat:@"Đội hình đang theo: %@ (%@).\n", comp.name, comp.levelling ?: @""];
    if (carry) [p appendFormat:@"Carry chính: %@ (%@).\n", carry.name, ItemNames(carry)];
    if (TFTGlobalStateText.length) [p appendFormat:@"Ván hiện tại: %@\n", TFTGlobalStateText];
    [p appendFormat:@"Đang ở cấp %ld. Đội nên ra sân ở cấp này: %@.\n", (long)L, Names([guide boardForLevel:L])];
    NSString *when = guide.timing[@(L)];
    if (when.length) [p appendFormat:@"Meta lên cấp %ld ở vòng %@. Cấp roll chính: %ld.\n", (long)L, when, (long)(guide.rollLevel ?: 8)];
    if (guide.augments.count) {
        NSMutableArray *a = [NSMutableArray array];
        for (NSUInteger i = 0; i < MIN(guide.augments.count, 5); i++) [a addObject:guide.augments[i].name];
        [p appendFormat:@"Lõi gợi ý: %@.\n", [a componentsJoinedByString:@", "]];
    }
    NSMutableArray *ul = [NSMutableArray array];
    for (TFTMetaUnit *u in comp.units) if (u.unlock.length) [ul addObject:[NSString stringWithFormat:@"%@ (%@)", u.name, u.unlock]];
    if (ul.count) [p appendFormat:@"Tướng cần mở khoá: %@.\n", [ul componentsJoinedByString:@"; "]];
    NSString *cz = CarouselText(comp, 4);
    if (cz.length) [p appendFormat:@"Đi chợ ưu tiên đồ thành phần: %@.\n", cz];
    NSArray *adv = TFTMetaAdvice(comp, guide, L, TFTGlobalInputText ?: @"");
    if (adv.count) [p appendFormat:@"Gợi ý theo meta: %@\n", [adv componentsJoinedByString:@"; "]];
    // Mẹo của TFT Academy (tiếng Anh) cho giai đoạn đang chơi + đồ ưu tiên đi chợ.
    NSString *round = nil;
    NSRange rr = [TFTGlobalStateText ?: @"" rangeOfString:@"\\d-\\d" options:NSRegularExpressionSearch];
    if (rr.location != NSNotFound) round = [TFTGlobalStateText substringWithRange:rr];
    NSString *tip = TFTLocalizedTip(round ? [comp tipForRound:round] : comp.tips.firstObject);
    if (tip.length) [p appendFormat:@"Mẹo TFT Academy: %@\n", tip];
    if (comp.carousel.count) {
        NSMutableArray *cz2 = [NSMutableArray array];
        for (TFTMetaItem *it in comp.carousel) [cz2 addObject:it.name];
        [p appendFormat:@"TFT Academy ưu tiên đi chợ: %@.\n", [cz2 componentsJoinedByString:@", "]];
    }
    [p appendString:TFTL(@"Chỉ đề xuất tướng thuộc đội meta trên. Hướng dẫn ngắn gọn cách đánh ở cấp này: giữ vàng hay roll, ưu tiên mua tướng nào, ghép đồ cho ai, xếp ai hàng trước.",
                         @"Only suggest units from the meta comp above. Answer in English. Briefly explain how to play at this level: save or roll, which units to buy, who gets items, who goes in the frontline.")];
    return p;
}



#pragma mark - Carousel & round plan

@implementation TFTCarouselPick
@end

NSArray<TFTCarouselPick *> *TFTCarouselPriority(TFTMetaComp *comp) {
    NSMutableDictionary<NSString *, TFTCarouselPick *> *m = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSMutableOrderedSet *> *who = [NSMutableDictionary dictionary];
    NSArray *carries = Carries(comp);
    for (TFTMetaUnit *u in comp.units) {
        NSInteger weight = (u == carries.firstObject) ? 3 : ([carries containsObject:u] ? 2 : 1);
        for (TFTMetaItem *it in u.items) {
            for (TFTMetaItem *c in it.components) {
                NSString *k = c.key.lowercaseString;
                if (!k.length) continue;
                TFTCarouselPick *p = m[k];
                if (!p) { p = [TFTCarouselPick new]; p.component = c; m[k] = p; who[k] = [NSMutableOrderedSet orderedSet]; }
                p.count += weight;
                [who[k] addObject:u.name];
            }
        }
    }
    for (NSString *k in m) m[k].forUnits = [who[k].array componentsJoinedByString:@", "];
    // count hiển thị = số món thực cần (không trọng số)
    NSArray *sorted = [m.allValues sortedArrayUsingComparator:^NSComparisonResult(TFTCarouselPick *a, TFTCarouselPick *b) {
        return a.count > b.count ? NSOrderedAscending : (a.count < b.count ? NSOrderedDescending : NSOrderedSame);
    }];
    for (TFTCarouselPick *p in sorted) {
        NSInteger real = 0;
        for (TFTMetaUnit *u in comp.units) for (TFTMetaItem *it in u.items) for (TFTMetaItem *c in it.components)
            if ([c.key.lowercaseString isEqualToString:p.component.key.lowercaseString]) real++;
        p.count = real;
    }
    return sorted;
}

static NSString *CarouselText(TFTMetaComp *comp, NSUInteger maxN) {
    NSArray *picks = TFTCarouselPriority(comp);
    NSMutableArray *n = [NSMutableArray array];
    for (NSUInteger i = 0; i < MIN(maxN, picks.count); i++) {
        TFTCarouselPick *p = picks[i];
        [n addObject:p.count > 1 ? [NSString stringWithFormat:@"%@ ×%ld", p.component.name, (long)p.count] : p.component.name];
    }
    return [n componentsJoinedByString:@", "];
}

BOOL TFTIsCarouselRound(NSString *round) {
    NSArray *p = [round componentsSeparatedByString:@"-"];
    return p.count == 2 && [p[0] integerValue] >= 2 && [p[1] integerValue] == 4;
}

NSString *TFTCarouselItemsLine(TFTMetaComp *comp, NSUInteger maxN) {
    if (comp.carousel.count) {   // TFT Academy có sẵn thứ tự đồ ưu tiên ở vòng đi chợ
        NSMutableArray *n = [NSMutableArray array];
        for (TFTMetaItem *it in comp.carousel) { if (n.count < maxN && it.name.length) [n addObject:it.name]; }
        if (n.count) return [n componentsJoinedByString:@" › "];
    }
    NSArray *picks = TFTCarouselPriority(comp);
    NSMutableArray *n = [NSMutableArray array];
    for (NSUInteger i = 0; i < MIN(maxN, picks.count); i++) {
        TFTCarouselPick *p = picks[i];
        NSString *who = [[p.forUnits componentsSeparatedByString:@", "] firstObject];
        [n addObject:(i == 0 && who.length) ? [NSString stringWithFormat:@"%@ (%@ %@)", p.component.name, TFTL(@"cho", @"for"), who] : p.component.name];
    }
    return [n componentsJoinedByString:@" › "];
}

NSString *TFTCarouselUnitsLine(TFTMetaComp *comp) {
    NSMutableArray *n = [NSMutableArray array];
    for (TFTMetaUnit *u in Carries(comp)) { if (n.count < 3) [n addObject:u.name]; }
    return [n componentsJoinedByString:@", "];
}

static NSInteger RoundNum(NSString *r) {
    NSArray *p = [r componentsSeparatedByString:@"-"];
    return p.count == 2 ? [p[0] integerValue] * 10 + [p[1] integerValue] : 0;
}

NSArray<NSDictionary<NSString *, NSString *> *> *TFTRoundPlan(TFTMetaComp *comp, TFTCompGuide *guide) {
    NSMutableArray *rows = [NSMutableArray array];
    void (^add)(NSString *, NSString *, NSString *) = ^(NSString *r, NSString *kind, NSString *text) {
        [rows addObject:@{@"round": r, @"kind": kind, @"text": text}];
    };
    NSInteger R = guide.rollLevel ?: 8;
    BOOL reroll = R <= 7;
    TFTMetaUnit *carry = Carries(comp).firstObject;
    NSString *carouselTop = CarouselText(comp, 3);
    NSArray *augs = guide.augments ?: @[];
    NSString *augText = @"";
    if (augs.count) {
        NSMutableArray *a = [NSMutableArray array];
        for (NSUInteger i = 0; i < MIN((NSUInteger)3, augs.count); i++) [a addObject:((TFTMetaItem *)augs[i]).name];
        augText = [a componentsJoinedByString:@", "];
    }

    add(@"1-1", @"carousel", [NSString stringWithFormat:TFTL(@"Đi chợ đầu: lấy tướng cầm %@.", @"First carousel: take a unit holding %@."), carouselTop.length ? carouselTop : TFTL(@"đồ thành phần cho carry", @"a carry component")]);
    add(@"1-4", @"tip", TFTL(@"Giữ tướng 2 sao rẻ, mua tướng của đội nếu ra shop. Chưa roll.", @"Keep cheap pairs, buy comp units you see. Don't roll."));
    add(@"2-1", @"augment", augText.length ? [NSString stringWithFormat:TFTL(@"Chọn lõi 1 — ưu tiên: %@.", @"Augment 1 — prefer: %@."), augText]
                                            : TFTL(@"Chọn lõi 1: ưu tiên lõi kinh tế hoặc đồ.", @"Augment 1: take econ or item augments."));
    for (NSNumber *L in @[@5, @6, @7, @8, @9]) {
        NSString *t = guide.timing[L];
        if (!t.length) continue;
        NSInteger lv = L.integerValue;
        NSString *text;
        if (lv == R) {
            text = reroll ? [NSString stringWithFormat:TFTL(@"Lên Lv%ld → bắt đầu SLOW ROLL phần vàng trên 50 tìm 3★.", @"Hit Lv%ld → start SLOW ROLLING above 50 gold for 3★."), (long)lv]
                          : [NSString stringWithFormat:TFTL(@"Lên Lv%ld → ROLL xuống ~20-30 vàng tìm %@ 2★.", @"Hit Lv%ld → ROLL down to ~20-30 gold for 2★ %@."), (long)lv, carry.name ?: @"carry"];
            add(t, @"roll", text);
        } else if (lv < R) {
            text = [NSString stringWithFormat:TFTL(@"Lên Lv%ld, giữ vàng lấy lãi, ghép đồ cho %@.", @"Go Lv%ld, save for interest, slam items for %@."), (long)lv, carry.name ?: @"carry"];
            add(t, @"level", text);
        } else {
            text = [NSString stringWithFormat:TFTL(@"Lên Lv%ld khi đủ vàng, thêm tướng giá cao, nâng tuyến trước.", @"Go Lv%ld when gold allows, add high-cost units, upgrade frontline."), (long)lv];
            add(t, @"level", text);
        }
    }
    add(@"2-4", @"carousel", [NSString stringWithFormat:TFTL(@"Đi chợ: ưu tiên %@.", @"Carousel: prioritise %@."), carouselTop]);
    add(@"3-2", @"augment", TFTL(@"Chọn lõi 2 — ưu tiên lõi tăng sức mạnh cho carry/tộc của đội.", @"Augment 2 — take power for your carry/trait."));
    add(@"3-4", @"carousel", [NSString stringWithFormat:TFTL(@"Đi chợ: ưu tiên %@ (lấy món còn thiếu để hoàn thiện đồ %@).", @"Carousel: prioritise %@ (finish %@'s items)."), carouselTop, carry.name ?: @"carry"]);
    add(@"4-2", @"augment", TFTL(@"Chọn lõi 3 — lõi giúp chốt đội hình hoặc tăng sức mạnh cuối trận.", @"Augment 3 — something that caps your board or late-game power."));
    add(@"4-4", @"carousel", TFTL(@"Đi chợ: lấy món còn thiếu cho carry, hoặc Thắt Lưng / Áo Choàng cho tank.", @"Carousel: grab the carry's missing piece, or Belt/Cloak for tanks."));
    add(@"5-4", @"carousel", TFTL(@"Đi chợ: món giúp hoàn thiện đồ cuối hoặc Xẻng/Ấn nếu có.", @"Carousel: finish last items or grab a Spatula/emblem."));
    [rows sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSInteger x = RoundNum(a[@"round"]), y = RoundNum(b[@"round"]);
        return x < y ? NSOrderedAscending : (x > y ? NSOrderedDescending : NSOrderedSame);
    }];
    return rows;
}

NSDictionary<NSString *, NSString *> *TFTNextRoundStep(TFTMetaComp *comp, TFTCompGuide *guide, int stage, int round) {
    NSInteger now = stage * 10 + round;
    for (NSDictionary *r in TFTRoundPlan(comp, guide)) if (RoundNum(r[@"round"]) >= now) return r;
    return nil;
}

#pragma mark - Hex board

static UIBezierPath *HexPath(CGFloat cx, CGFloat cy, CGFloat r) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    for (int k = 0; k < 6; k++) {
        CGFloat a = (CGFloat)(-M_PI_2 + k * M_PI / 3.0);
        CGPoint pt = CGPointMake(cx + r * cos(a), cy + r * sin(a));
        if (k == 0) [p moveToPoint:pt]; else [p addLineToPoint:pt];
    }
    [p closePath];
    return p;
}

CGSize TFTHexBoardSizeForWidth(CGFloat width) {
    CGFloat W = width / 7.5;
    return CGSizeMake(width, ceil(W * 1.1547 * 3.25) + 2);
}

void TFTDrawHexBoard(NSArray<TFTMetaUnit *> *units, CGRect rect) {
    CGFloat W = rect.size.width / 7.5;
    CGFloat H = W * 1.1547;
    if (H * 3.25 > rect.size.height) { H = rect.size.height / 3.25; W = H / 1.1547; }
    CGFloat boardW = W * 7.5, r = H / 2.0, vstep = H * 0.75;
    CGFloat x0 = rect.origin.x + (rect.size.width - boardW) / 2.0;
    CGFloat y0 = rect.origin.y + (rect.size.height - H * 3.25) / 2.0;
    NSMutableDictionary *byPos = [NSMutableDictionary dictionary];
    for (TFTMetaUnit *u in units) if (u.pos >= 0 && u.pos < 28) byPos[@(u.pos)] = u;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    UIColor *gold = [UIColor colorWithRed:1 green:0.84 blue:0.3 alpha:1];
    for (NSInteger row = 0; row < 4; row++) {
        for (NSInteger col = 0; col < 7; col++) {
            CGFloat cx = x0 + W / 2.0 + col * W + ((row % 2) ? W / 2.0 : 0);
            CGFloat cy = y0 + r + row * vstep;
            TFTMetaUnit *u = byPos[@(row * 7 + col)];
            UIBezierPath *hex = HexPath(cx, cy, r - 1.2);
            if (!u) {
                [[UIColor colorWithWhite:1 alpha:0.07] setFill];
                [hex fill];
                [[UIColor colorWithWhite:1 alpha:0.16] setStroke];
                hex.lineWidth = 1;
                [hex stroke];
                continue;
            }
            CGContextSaveGState(ctx);
            [hex addClip];
            UIImage *img = [TFTImageLoader cachedImageForURL:u.imageURL];
            CGRect box = CGRectMake(cx - W / 2.0, cy - r, W, H);
            if (img) {
                CGFloat sc = MAX(box.size.width / img.size.width, box.size.height / img.size.height);
                CGSize sz = CGSizeMake(img.size.width * sc, img.size.height * sc);
                [img drawInRect:CGRectMake(cx - sz.width / 2, cy - sz.height / 2, sz.width, sz.height)];
            } else {
                [[UIColor colorWithWhite:0.22 alpha:1] setFill];
                UIRectFill(box);
            }
            if (W >= 50 && u.name.length) {
                CGRect band = CGRectMake(box.origin.x, cy + r * 0.38, W, r * 0.4);
                [[UIColor colorWithWhite:0 alpha:0.55] setFill];
                UIRectFillUsingBlendMode(band, kCGBlendModeNormal);
                NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
                ps.alignment = NSTextAlignmentCenter;
                ps.lineBreakMode = NSLineBreakByTruncatingTail;
                [u.name drawInRect:CGRectInset(band, 2, 0) withAttributes:@{NSFontAttributeName: TFTRoundedFont(MAX(8, W * 0.17), UIFontWeightBold),
                                                                            NSForegroundColorAttributeName: UIColor.whiteColor, NSParagraphStyleAttributeName: ps}];
            }
            CGContextRestoreGState(ctx);
            hex.lineWidth = MAX(1.5, W * 0.075);
            [TFTCostColor(u.cost) setStroke];
            [hex stroke];
            if (u.star >= 2) {
                NSString *stars = u.star >= 3 ? @"★★★" : @"★★";
                NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
                ps.alignment = NSTextAlignmentCenter;
                NSShadow *sh = [NSShadow new]; sh.shadowColor = UIColor.blackColor; sh.shadowBlurRadius = 2;
                [stars drawInRect:CGRectMake(cx - W / 2, cy - r - W * 0.06, W, W * 0.3)
                   withAttributes:@{NSFontAttributeName: TFTRoundedFont(MAX(7, W * 0.2), UIFontWeightHeavy),
                                    NSForegroundColorAttributeName: gold, NSParagraphStyleAttributeName: ps, NSShadowAttributeName: sh}];
            }
            NSUInteger ni = MIN(u.items.count, 3);
            CGFloat is = W * 0.27;
            CGFloat ix = cx - ni * is / 2.0, iy = cy + r * 0.02 + (W >= 50 ? -r * 0.4 : r * 0.28);
            for (NSUInteger k = 0; k < ni; k++) {
                CGRect ir = CGRectMake(ix + k * is, iy, is - 1, is - 1);
                UIImage *ii = [TFTImageLoader cachedImageForURL:u.items[k].imageURL];
                [[UIColor colorWithWhite:0 alpha:0.6] setFill];
                UIRectFill(CGRectInset(ir, -0.5, -0.5));
                if (ii) [ii drawInRect:ir];
            }
        }
    }
}

@implementation TFTHexBoardView
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor colorWithRed:0.05 green:0.07 blue:0.11 alpha:1];
        self.layer.cornerRadius = 12;
        self.contentMode = UIViewContentModeRedraw;
        [[self.heightAnchor constraintEqualToAnchor:self.widthAnchor multiplier:0.52] setActive:YES];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(setNeedsDisplay) name:TFTImageLoaderDidLoadNotification object:nil];
    }
    return self;
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
- (void)setUnits:(NSArray<TFTMetaUnit *> *)units { _units = [units copy]; [self setNeedsDisplay]; }
- (void)drawRect:(CGRect)rect {
    (void)rect;
    TFTDrawHexBoard(_units ?: @[], CGRectInset(self.bounds, 6, 6));
}
@end

#pragma mark - Meta advice

static NSString *NormN(NSString *n) {
    NSString *s = [n.lowercaseString stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil];
    NSMutableString *o = [NSMutableString string];
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if ([NSCharacterSet.alphanumericCharacterSet characterIsMember:c]) [o appendFormat:@"%C", c];
    }
    return o;
}

// Lấy danh sách tên tướng sau nhãn (vd "Shop:", "Trên sàn:") — bỏ phần sao, giá, [đồ].
static NSArray<NSString *> *UnitsAfter(NSString *text, NSArray<NSString *> *labels) {
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSString *low = line.lowercaseString;
        for (NSString *lab in labels) {
            NSRange r = [low rangeOfString:lab];
            if (r.location == NSNotFound) continue;
            NSString *rest = [line substringFromIndex:NSMaxRange(r)];
            NSMutableString *clean = [NSMutableString string];
            int depth = 0;
            for (NSUInteger i = 0; i < rest.length; i++) {
                unichar c = [rest characterAtIndex:i];
                if (c == '[' || c == '(') depth++;
                else if (c == ']' || c == ')') depth = MAX(0, depth - 1);
                else if (depth == 0) [clean appendFormat:@"%C", c];
            }
            NSMutableArray *out = [NSMutableArray array];
            for (NSString *tok in [clean componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@",;."]]) {
                NSString *t = [tok stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
                NSRange cut = [t rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789★*"]];
                if (cut.location != NSNotFound) t = [t substringToIndex:cut.location];
                t = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
                if (t.length >= 2 && ![t.lowercaseString isEqualToString:@"không"] && ![t.lowercaseString isEqualToString:@"none"]) [out addObject:t];
            }
            return out;
        }
    }
    return @[];
}

NSArray<NSString *> *TFTMetaAdvice(TFTMetaComp *comp, TFTCompGuide *guide, NSInteger level, NSString *text) {
    if (!comp) return @[];
    NSMutableDictionary *compUnits = [NSMutableDictionary dictionary];
    for (TFTMetaUnit *u in comp.units) compUnits[NormN(u.name)] = u;
    NSArray *levelBoard = guide ? [guide boardForLevel:level] : comp.units;
    NSMutableSet *levelSet = [NSMutableSet set];
    for (TFTMetaUnit *u in levelBoard) { [levelSet addObject:NormN(u.name)]; if (!compUnits[NormN(u.name)]) compUnits[NormN(u.name)] = u; }

    NSArray *shop = UnitsAfter(text ?: @"", @[@"shop:", @"cửa hàng:"]);
    NSArray *board = UnitsAfter(text ?: @"", @[@"trên sàn:", @"board:", @"trên sân:"]);
    NSArray *bench = UnitsAfter(text ?: @"", @[@"hàng chờ:", @"bench:"]);
    NSMutableSet *owned = [NSMutableSet set];
    for (NSString *n in [board arrayByAddingObjectsFromArray:bench]) [owned addObject:NormN(n)];

    NSMutableArray *buy = [NSMutableArray array], *sell = [NSMutableArray array], *up = [NSMutableArray array], *down = [NSMutableArray array];
    NSMutableSet *seenBuy = [NSMutableSet set];
    for (NSString *n in shop) {
        NSString *k = NormN(n);
        if (compUnits[k] && ![seenBuy containsObject:k]) {
            [seenBuy addObject:k];
            [buy addObject:[owned containsObject:k] ? [NSString stringWithFormat:TFTL(@"%@ (nâng sao)", @"%@ (upgrade)"), n] : n];
        }
    }
    for (NSString *n in bench) {
        NSString *k = NormN(n);
        if (!compUnits[k]) [sell addObject:n];
        else if ([levelSet containsObject:k]) [up addObject:n];
    }
    for (NSString *n in board) if (![levelSet containsObject:NormN(n)] && !compUnits[NormN(n)]) [down addObject:n];
    NSMutableSet *have = [NSMutableSet set];
    for (NSString *n in board) [have addObject:NormN(n)];
    for (NSString *n in bench) [have addObject:NormN(n)];
    NSMutableArray *missing = [NSMutableArray array];
    for (TFTMetaUnit *u in levelBoard) if (![have containsObject:NormN(u.name)]) [missing addObject:u.name];

    NSMutableArray *out = [NSMutableArray array];
    if (buy.count) [out addObject:[NSString stringWithFormat:TFTL(@"🛒 Mua: %@", @"🛒 Buy: %@"), [buy componentsJoinedByString:@", "]]];
    if (sell.count) [out addObject:[NSString stringWithFormat:TFTL(@"💸 Bán (ngoài đội): %@", @"💸 Sell (off-comp): %@"), [sell componentsJoinedByString:@", "]]];
    if (up.count) [out addObject:[NSString stringWithFormat:TFTL(@"⬆️ Đưa lên sân: %@%@", @"⬆️ Field: %@%@"), [up componentsJoinedByString:@", "],
                                  down.count ? [NSString stringWithFormat:TFTL(@" (thay %@)", @" (replace %@)"), [down componentsJoinedByString:@", "]] : @""]];
    else if (down.count) [out addObject:[NSString stringWithFormat:TFTL(@"🔄 Tạm giữ, thay dần: %@", @"🔄 Placeholders to replace: %@"), [down componentsJoinedByString:@", "]]];
    if (missing.count && (board.count || bench.count))
        [out addObject:[NSString stringWithFormat:TFTL(@"🎯 Còn thiếu cho Lv%ld: %@", @"🎯 Still need for Lv%ld: %@"), (long)level, [missing componentsJoinedByString:@", "]]];
    TFTMetaUnit *carry = Carries(comp).firstObject;
    if (carry) [out addObject:[NSString stringWithFormat:TFTL(@"🎒 Dồn đồ cho %@: %@", @"🎒 Items to %@: %@"), carry.name, ItemNames(carry)]];
    if (!(board.count || bench.count || shop.count))
        [out insertObject:TFTL(@"ℹ️ Nhập shop / trên sàn / hàng chờ ở tab HUD & AI để có gợi ý mua bán.", @"ℹ️ Fill in shop / board / bench in the HUD & AI tab for buy/sell tips.") atIndex:0];
    return out;
}

#pragma mark - HUD model + view

@implementation TFTHUDModel
@end

__attribute__((unused)) static void DrawText(NSString *s, CGRect r, UIFont *f, UIColor *c, NSTextAlignment align, NSInteger lines) {
    if (!s.length) return;
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
    ps.alignment = align;
    ps.lineBreakMode = lines == 1 ? NSLineBreakByTruncatingTail : NSLineBreakByWordWrapping;
    NSMutableAttributedString *a = [TFTRichText(s, f, c) mutableCopy];
    [a addAttribute:NSParagraphStyleAttributeName value:ps range:NSMakeRange(0, a.length)];
    [a drawWithRect:r options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine context:nil];
}

static CGFloat DrawChip(NSString *text, CGFloat x, CGFloat y, CGFloat hgt, UIFont *f, UIColor *fg, UIColor *bg) {
    CGFloat tw = ceil([text sizeWithAttributes:@{NSFontAttributeName: f}].width);
    CGFloat padX = hgt * 0.38;
    CGRect r = CGRectMake(x, y, tw + 2 * padX, hgt);
    [bg setFill];
    [[UIBezierPath bezierPathWithRoundedRect:r cornerRadius:hgt * 0.32] fill];
    [text drawAtPoint:CGPointMake(x + padX, y + (hgt - f.lineHeight) / 2) withAttributes:@{NSFontAttributeName: f, NSForegroundColorAttributeName: fg}];
    return r.size.width;
}

// HUD gọn: hàng chip Vòng · Vàng · Cấp (ván thật) → 1 dòng việc cần làm → bàn cờ → mốc kế tiếp → AI.
static void DrawHUD(TFTHUDModel *m, CGRect bounds, BOOL pip) {
    CGFloat w = bounds.size.width, h = bounds.size.height;
    [[UIColor colorWithRed:0.05 green:0.07 blue:0.11 alpha:1] setFill];
    [[UIBezierPath bezierPathWithRect:bounds] fill];
    CGFloat p = MAX(8, w * 0.03);
    CGFloat fs = MAX(10, MIN(h / 14.5, w / 24));
    UIFont *chipF = TFTRoundedFont(fs * 1.02, UIFontWeightBold);
    UIColor *goldC = [UIColor colorWithRed:0.98 green:0.82 blue:0.36 alpha:1];
    UIColor *cyan = [UIColor colorWithRed:0.55 green:0.85 blue:1.0 alpha:1];
    UIColor *chipBg = [UIColor colorWithWhite:1 alpha:0.09];

    // Hàng 1: chip ván thật
    __block CGFloat y = p * 0.8;
    CGFloat chipH = ceil(fs * 1.55);
    CGFloat x = p, gap = fs * 0.4;
    if (m.live) {
        CGFloat d = fs * 0.5;
        [[UIColor colorWithRed:0.35 green:0.9 blue:0.5 alpha:1] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(x, y + (chipH - d) / 2, d, d)] fill];
        x += d + gap;
    }
    (void)pip;
    if (!m.round.length) {
        x += DrawChip(m.phaseText.length ? m.phaseText : TFTL(@"Chưa vào trận", @"Not in a game"), x, y, chipH, chipF, [UIColor colorWithWhite:0.85 alpha:1], chipBg) + gap;
    } else {
        NSString *roundT = [NSString stringWithFormat:@"%@ %@", TFTL(@"Vòng", @"Stage"), m.round];
        x += DrawChip(roundT, x, y, chipH, chipF, UIColor.whiteColor, chipBg) + gap;
        NSString *goldT = m.gold >= 0 ? [NSString stringWithFormat:TFTL(@"%ld vàng", @"%ld gold"), (long)m.gold] : TFTL(@"? vàng", @"? gold");
        x += DrawChip(goldT, x, y, chipH, chipF, goldC, [goldC colorWithAlphaComponent:0.16]) + gap;
        NSString *lvT = m.level > 0 ? [NSString stringWithFormat:@"Lv%ld", (long)m.level] : @"Lv?";
        x += DrawChip(lvT, x, y, chipH, chipF, cyan, [cyan colorWithAlphaComponent:0.16]) + gap;
        if (m.place > 0) {
            UIColor *pc = m.place <= 4 ? [UIColor colorWithRed:0.38 green:0.88 blue:0.56 alpha:1] : [UIColor colorWithRed:1.0 green:0.5 blue:0.45 alpha:1];
            NSString *pt = m.hp >= 0 ? [NSString stringWithFormat:TFTL(@"Top %ld · %ld máu", @"#%ld · %ld HP"), (long)m.place, (long)m.hp]
                                     : [NSString stringWithFormat:@"Top %ld", (long)m.place];
            CGFloat pw = ceil([pt sizeWithAttributes:@{NSFontAttributeName: chipF}].width) + chipH * 0.76;
            if (x + pw <= w - p) x += DrawChip(pt, x, y, chipH, chipF, pc, [pc colorWithAlphaComponent:0.16]) + gap;
        }
    }
    if (m.previewLevel > 0) {
        NSInteger pv = m.previewLevel;
        NSString *pvT = [NSString stringWithFormat:@"%@ Lv%ld", TFTL(@"Xem", @"View"), (long)pv];
        UIFont *pf = TFTRoundedFont(fs * 0.85, UIFontWeightSemibold);
        CGFloat pw = ceil([pvT sizeWithAttributes:@{NSFontAttributeName: pf}].width) + chipH * 0.76;
        if (x + pw <= w - p) DrawChip(pvT, w - p - pw, y, chipH, pf, [UIColor colorWithWhite:0.75 alpha:1], [UIColor colorWithWhite:1 alpha:0.05]);
    }
    y += chipH + fs * 0.45;

    // Dấu bản quyền (góc phải hàng chip). Bị sửa → báo bản bị sửa đổi.
    {
        UIFont *bf = TFTRoundedFont(fs * 0.62, UIFontWeightBold);
        NSString *tag = [@"© " stringByAppendingString:TFTBrandShort()];
        CGSize ts = [tag sizeWithAttributes:@{NSFontAttributeName: bf}];
        if (x + ts.width + 4 <= w - p)
            [tag drawAtPoint:CGPointMake(w - p - ts.width, p * 0.8 + (chipH - bf.lineHeight) / 2)
              withAttributes:@{NSFontAttributeName: bf, NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.35]}];
        if (!TFTBrandOK()) { m.alert = @"Bản TFT Coach bị sửa đổi — hãy tải bản gốc"; m.alertColor = UIColor.systemRedColor; m.decision = @""; }
    }
    // Phần chữ: hiện ĐỦ 100% (tự xuống dòng, tự thu nhỏ chữ cho vừa). Bàn cờ chỉ hiện khi còn chỗ.
    CGFloat textW = w - 2 * p;
    NSMutableArray<NSArray *> *blocks = [NSMutableArray array];   // [chữ, hệ số cỡ, đậm?, màu]
    if (m.alert.length) [blocks addObject:@[m.alert, @1.0, @YES, m.alertColor ?: UIColor.whiteColor]];
    for (NSString *ln in [m.metaLine componentsSeparatedByString:@"\n"])
        if (ln.length) [blocks addObject:@[ln, @0.86, @NO, [UIColor colorWithRed:0.98 green:0.86 blue:0.52 alpha:1]]];
    if (m.decision.length) [blocks addObject:@[m.decision, @0.86, @NO, cyan]];
    NSMutableArray<NSArray *> *foot = [NSMutableArray array];
    for (NSString *ln in [m.footer componentsSeparatedByString:@"\n"])
        if (ln.length) [foot addObject:@[ln, @0.72, @NO, [UIColor colorWithRed:0.68 green:0.74 blue:0.84 alpha:1]]];

    CGFloat (^heightOf)(NSArray<NSArray *> *, CGFloat) = ^CGFloat(NSArray<NSArray *> *bs, CGFloat sc) {
        CGFloat t = 0;
        for (NSArray *b in bs) {
            UIFont *f = TFTRoundedFont(fs * sc * [b[1] doubleValue], [b[2] boolValue] ? UIFontWeightBold : UIFontWeightSemibold);
            NSAttributedString *a = TFTRichText(b[0], f, b[3]);
            t += ceil([a boundingRectWithSize:CGSizeMake(textW, CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin context:nil].size.height) + fs * sc * 0.28;
        }
        return t;
    };
    CGFloat availAll = h - y - p * 0.6;
    CGFloat minBoard = h * 0.28;
    CGFloat sc = 1.0, need = 0;
    BOOL showBoard = YES;
    for (int i = 0; i < 12; i++) {
        need = heightOf(blocks, sc) + heightOf(foot, sc);
        if (need + (showBoard ? minBoard : 0) <= availAll) break;
        if (sc > 0.72) sc *= 0.94;             // thu nhỏ chữ trước
        else if (showBoard) { showBoard = NO; sc = 1.0; }   // vẫn không vừa → bỏ bàn cờ, chữ to lại
        else sc *= 0.94;
    }

    void (^drawBlocks)(NSArray<NSArray *> *) = ^(NSArray<NSArray *> *bs) {
        for (NSArray *b in bs) {
            UIFont *f = TFTRoundedFont(fs * sc * [b[1] doubleValue], [b[2] boolValue] ? UIFontWeightBold : UIFontWeightSemibold);
            NSMutableAttributedString *a = [TFTRichText(b[0], f, b[3]) mutableCopy];
            NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
            ps.lineBreakMode = NSLineBreakByWordWrapping;
            ps.lineSpacing = 1;
            [a addAttribute:NSParagraphStyleAttributeName value:ps range:NSMakeRange(0, a.length)];
            CGFloat bh = ceil([a boundingRectWithSize:CGSizeMake(textW, CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin context:nil].size.height);
            [a drawWithRect:CGRectMake(p, y, textW, bh) options:NSStringDrawingUsesLineFragmentOrigin context:nil];
            y += bh + fs * sc * 0.28;
        }
    };
    drawBlocks(blocks);
    CGFloat footH = heightOf(foot, sc);
    if (showBoard) {
        CGFloat boardH = h - y - footH - p * 0.6;
        if (boardH > 30) {
            // đường kẻ mảnh tách phần chữ và bàn cờ
            [[UIColor colorWithWhite:1 alpha:0.06] setFill];
            UIRectFill(CGRectMake(p, y - fs * 0.12, textW, 1));
            TFTDrawHexBoard(m.units ?: @[], CGRectMake(p, y + fs * 0.1, textW, boardH - fs * 0.1));
        }
    }
    y = h - footH - p * 0.45;
    drawBlocks(foot);
}

@interface TFTHUDCanvas : UIView
@property (nonatomic, weak) TFTLiveHUDView *owner;
@end

@implementation TFTLiveHUDView {
    TFTHUDCanvas *_canvas;
    UIView *_cover;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.layer.cornerRadius = 14;
        self.clipsToBounds = YES;
        self.backgroundColor = UIColor.blackColor;
        _cover = [[UIView alloc] initWithFrame:self.bounds];
        _cover.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _cover.backgroundColor = [UIColor colorWithRed:0.05 green:0.07 blue:0.11 alpha:1];
        _cover.userInteractionEnabled = NO;
        [self addSubview:_cover];
        _canvas = [[TFTHUDCanvas alloc] initWithFrame:self.bounds];
        _canvas.owner = self;
        _canvas.opaque = NO;
        _canvas.backgroundColor = UIColor.clearColor;
        _canvas.contentMode = UIViewContentModeRedraw;
        _canvas.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _canvas.userInteractionEnabled = NO;
        [self addSubview:_canvas];
        _model = [TFTHUDModel new];
        [[self.heightAnchor constraintEqualToAnchor:self.widthAnchor multiplier:0.84] setActive:YES];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(imageLoaded) name:TFTImageLoaderDidLoadNotification object:nil];
    }
    return self;
}

- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }

- (void)imageLoaded {
    [_canvas setNeedsDisplay];
    if (self.onImagesLoaded) self.onImagesLoaded();
}

- (void)setModel:(TFTHUDModel *)model {
    NSString *oldKey = [NSString stringWithFormat:@"%@|%@|%ld|%ld|%@", _model.round, _model.levelText, (long)_model.level, (long)_model.previewLevel, _model.alert];
    NSString *newKey = [NSString stringWithFormat:@"%@|%@|%ld|%ld|%@", model.round, model.levelText, (long)model.level, (long)model.previewLevel, model.alert];
    _model = model;
    if (![oldKey isEqualToString:newKey]) {
        CATransition *fade = [CATransition animation];
        fade.type = kCATransitionFade;
        fade.duration = 0.3;
        fade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [_canvas.layer addAnimation:fade forKey:@"fade"];
    }
    [_canvas setNeedsDisplay];
}

- (UIImage *)renderImageWithSize:(CGSize)size pip:(BOOL)pip {
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.scale = 1.0;
    fmt.opaque = YES;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt];
    TFTHUDModel *m = _model;
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        (void)ctx;
        DrawHUD(m, CGRectMake(0, 0, size.width, size.height), pip);
    }];
}
@end

@implementation TFTHUDCanvas
- (void)drawRect:(CGRect)rect {
    (void)rect;
    DrawHUD(self.owner.model, self.bounds, NO);
}
@end

#pragma mark - Comp detail

@implementation TFTCompDetailViewController {
    TFTMetaComp *_comp;
    TFTCompGuide *_guide;
    CGFloat _fs;
    NSInteger _level;
    UIStackView *_stack;
    UISegmentedControl *_levelSeg;
    UILabel *_levelInfo;
    TFTUnitsGridView *_grid;
    TFTHexBoardView *_hex;
    UILabel *_adviceLabel;
    UILabel *_tips;
    UIButton *_aiButton;
    UILabel *_aiText;
    UIStackView *_augBox;
    UIStackView *_itemBox;
    UIStackView *_roundBox;
    UIStackView *_unlockBox;
    UIView *_unlockTitle;
    UIStackView *_carouselBox;
    UILabel *_noteLabel;
    BOOL _aiBusy;
    UIStackView *_academyTips;
    UILabel *_academySrc;
}

- (instancetype)initWithComp:(TFTMetaComp *)comp fontSize:(CGFloat)fontSize level:(NSInteger)level {
    if ((self = [super init])) {
        _comp = comp;
        _fs = MAX(14, fontSize - 2);
        _level = MIN(10, MAX(5, level));
        _guide = [TFTMetaStore.shared fallbackGuideForComp:comp];
    }
    return self;
}

- (UILabel *)label:(CGFloat)size weight:(UIFontWeight)w color:(UIColor *)c {
    UILabel *l = [UILabel new];
    l.numberOfLines = 0;
    l.font = TFTRoundedFont(size, w);
    l.textColor = c;
    return l;
}

- (UIView *)section:(NSString *)title {
    return [self section:title icon:nil color:nil];
}

- (UIView *)section:(NSString *)title icon:(NSString *)icon color:(UIColor *)color {
    UILabel *l = [self label:_fs + 1 weight:UIFontWeightHeavy color:UIColor.labelColor];
    NSMutableAttributedString *a = [NSMutableAttributedString new];
    if (icon) {
        NSTextAttachment *att = [NSTextAttachment textAttachmentWithImage:TFTBadgeIcon(icon, color ?: UIColor.systemTealColor, _fs + 8)];
        att.bounds = CGRectMake(0, -6, _fs + 8, _fs + 8);
        [a appendAttributedString:[NSAttributedString attributedStringWithAttachment:att]];
        [a appendAttributedString:[[NSAttributedString alloc] initWithString:@"  "]];
    }
    [a appendAttributedString:[[NSAttributedString alloc] initWithString:title]];
    l.attributedText = a;
    return l;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.title = _comp.name;
    NSString *followed = [NSUserDefaults.standardUserDefaults stringForKey:@"selectedMetaCompId"];
    BOOL isFollowed = [followed isEqualToString:_comp.compId];
    UIBarButtonItem *follow = [[UIBarButtonItem alloc] initWithTitle:isFollowed ? TFTL(@"✓ Đang theo", @"✓ Following") : TFTL(@"Theo đội này", @"Follow")
                                                               style:UIBarButtonItemStyleDone target:self action:@selector(followTapped:)];
    [follow setTitleTextAttributes:@{NSFontAttributeName: TFTRoundedFont(18, UIFontWeightBold)} forState:UIControlStateNormal];
    self.navigationItem.rightBarButtonItem = follow;
    if (self.navigationController.viewControllers.firstObject == self) {
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithImage:TFTBadgeIcon(@"xmark", UIColor.systemGrayColor, 28) style:UIBarButtonItemStylePlain target:self action:@selector(closeTapped)];
    }

    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.alwaysBounceVertical = YES;
    [self.view addSubview:scroll];
    _stack = [UIStackView new];
    _stack.axis = UILayoutConstraintAxisVertical;
    _stack.spacing = 12;
    _stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:_stack];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:g.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [_stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:12],
        [_stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-30],
        [_stack.leadingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.leadingAnchor constant:14],
        [_stack.trailingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.trailingAnchor constant:-14],
    ]];

    // Đội hình cuối (như lolchess)
    TFTCompCardView *card = [TFTCompCardView new];
    card.compact = YES;
    card.fontSize = _fs;
    card.maxTileSide = 58;
    [card showComp:_comp];
    [_stack addArrangedSubview:card];

    // Mẹo theo giai đoạn (TFT Academy) — tự dịch sang tiếng Việt, cập nhật khi dịch xong
    if (_comp.tips.count) {
        [_stack addArrangedSubview:[self section:TFTL(@"Mẹo từng giai đoạn", @"Stage tips") icon:@"sparkles" color:[UIColor colorWithRed:0.55 green:0.75 blue:1 alpha:1]]];
        _academyTips = [UIStackView new];
        _academyTips.axis = UILayoutConstraintAxisVertical;
        _academyTips.spacing = 10;
        [_stack addArrangedSubview:_academyTips];
        _academySrc = [self label:12 weight:UIFontWeightRegular color:UIColor.tertiaryLabelColor];
        [_stack addArrangedSubview:_academySrc];
        [self buildAcademyTips];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(buildAcademyTips) name:TFTMetaStoreDidUpdateNotification object:nil];
        [TFTMetaStore.shared translateTipsOfComp:_comp];
    }

    // Theo cấp
    [_stack addArrangedSubview:[self section:TFTL(@"Đội hình theo cấp", @"Board by level") icon:@"square.grid.3x3.fill" color:[UIColor colorWithRed:1 green:0.8 blue:0.35 alpha:1]]];
    _levelSeg = [[UISegmentedControl alloc] initWithItems:@[@"Lv5", @"Lv6", @"Lv7", @"Lv8", @"Lv9", @"Lv10"]];
    [_levelSeg setTitleTextAttributes:@{NSFontAttributeName: TFTRoundedFont(MIN(20, _fs - 1), UIFontWeightBold)} forState:UIControlStateNormal];
    [_levelSeg.heightAnchor constraintEqualToConstant:46].active = YES;
    _levelSeg.selectedSegmentIndex = _level - 5;
    [_levelSeg addTarget:self action:@selector(levelChanged) forControlEvents:UIControlEventValueChanged];
    [_stack addArrangedSubview:_levelSeg];
    _levelInfo = [self label:MAX(14, _fs - 3) weight:UIFontWeightSemibold color:UIColor.systemTealColor];
    [_stack addArrangedSubview:_levelInfo];
    _hex = [TFTHexBoardView new];
    [_stack addArrangedSubview:_hex];
    UILabel *hexHint = [self label:12 weight:UIFontWeightRegular color:UIColor.tertiaryLabelColor];
    hexHint.text = TFTL(@"Hàng trên cùng = hàng đầu (gần địch). Viền màu = giá tướng.", @"Top row = front row (closest to enemy). Border colour = unit cost.");
    [_stack addArrangedSubview:hexHint];
    _grid = [TFTUnitsGridView new];
    _grid.fontSize = MAX(11, _fs - 7);
    _grid.maxSide = 52;
    [_stack addArrangedSubview:_grid];

    [_stack addArrangedSubview:[self section:TFTL(@"Cách đánh ở cấp này", @"How to play this level") icon:@"text.book.closed.fill" color:[UIColor colorWithRed:1 green:0.9 blue:0.4 alpha:1]]];
    _tips = [self label:MAX(14, _fs - 3) weight:UIFontWeightRegular color:UIColor.labelColor];
    [_stack addArrangedSubview:_tips];
    [_stack addArrangedSubview:[self section:TFTL(@"Gợi ý theo meta (từ ván của bạn)", @"Meta tips (from your game)") icon:@"scope" color:[UIColor colorWithRed:1 green:0.55 blue:0.3 alpha:1]]];
    _adviceLabel = [self label:MAX(14, _fs - 3) weight:UIFontWeightSemibold color:[UIColor colorWithRed:0.98 green:0.80 blue:0.40 alpha:1]];
    [_stack addArrangedSubview:_adviceLabel];

    UIButtonConfiguration *ac = [UIButtonConfiguration filledButtonConfiguration];
    ac.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    ac.image = TFTBadgeIcon(@"sparkle", [UIColor colorWithRed:0.62 green:0.48 blue:1 alpha:1], 26);
    ac.baseBackgroundColor = [UIColor colorWithRed:0.42 green:0.30 blue:0.95 alpha:1];
    ac.imagePadding = 8;
    ac.contentInsets = NSDirectionalEdgeInsetsMake(14, 12, 14, 12);
    _aiButton = [UIButton buttonWithConfiguration:ac primaryAction:nil];
    [_aiButton addTarget:self action:@selector(askAI) forControlEvents:UIControlEventTouchUpInside];
    [_stack addArrangedSubview:_aiButton];
    _aiText = [self label:MAX(14, _fs - 3) weight:UIFontWeightMedium color:UIColor.systemBlueColor];
    [_stack addArrangedSubview:_aiText];
    _aiButton.hidden = YES;   // AI chạy tự động trong trận, không cần nút hỏi
    _aiText.hidden = YES;

    _unlockTitle = [self section:TFTL(@"Mở khoá tướng", @"Champion unlocks") icon:@"lock.open.fill" color:[UIColor colorWithRed:0.4 green:0.9 blue:0.6 alpha:1]];
    [_stack addArrangedSubview:_unlockTitle];
    _unlockBox = [UIStackView new];
    _unlockBox.axis = UILayoutConstraintAxisVertical;
    _unlockBox.spacing = 10;
    [_stack addArrangedSubview:_unlockBox];

    [_stack addArrangedSubview:[self section:TFTL(@"Lộ trình theo vòng", @"Round-by-round plan") icon:@"timeline.selection" color:[UIColor colorWithRed:0.4 green:0.85 blue:1 alpha:1]]];
    _roundBox = [UIStackView new];
    _roundBox.axis = UILayoutConstraintAxisVertical;
    _roundBox.spacing = 8;
    [_stack addArrangedSubview:_roundBox];

    [_stack addArrangedSubview:[self section:TFTL(@"Đi chợ: ưu tiên đồ", @"Carousel priority") icon:@"arrow.triangle.2.circlepath" color:[UIColor colorWithRed:1 green:0.7 blue:0.35 alpha:1]]];
    _carouselBox = [UIStackView new];
    _carouselBox.axis = UILayoutConstraintAxisVertical;
    _carouselBox.spacing = 8;
    [_stack addArrangedSubview:_carouselBox];

    [_stack addArrangedSubview:[self section:TFTL(@"Lõi gợi ý", @"Recommended augments") icon:@"seal.fill" color:[UIColor colorWithRed:0.7 green:0.55 blue:1 alpha:1]]];
    _augBox = [UIStackView new];
    _augBox.axis = UILayoutConstraintAxisVertical;
    _augBox.spacing = 8;
    [_stack addArrangedSubview:_augBox];

    [_stack addArrangedSubview:[self section:TFTL(@"Trang bị chủ lực", @"Core items") icon:@"shield.lefthalf.filled" color:[UIColor colorWithRed:0.3 green:0.85 blue:1 alpha:1]]];
    _itemBox = [UIStackView new];
    _itemBox.axis = UILayoutConstraintAxisVertical;
    _itemBox.spacing = 10;
    [_stack addArrangedSubview:_itemBox];

    _noteLabel = [self label:13 weight:UIFontWeightRegular color:UIColor.tertiaryLabelColor];
    [_stack addArrangedSubview:_noteLabel];

    [self buildItems];
    [self reloadGuide];
    [TFTMetaStore.shared loadGuideForComp:_comp done:^(TFTCompGuide *guide) {
        self->_guide = guide;
        [self reloadGuide];
    }];
}

- (void)buildAcademyTips {
    if (!_academyTips) return;
    for (UIView *v in _academyTips.arrangedSubviews) { [_academyTips removeArrangedSubview:v]; [v removeFromSuperview]; }
    BOOL allVi = YES;
    for (NSString *t0 in _comp.tips) {
        NSString *t = TFTLocalizedTip(t0);
        NSRange c0 = [t0 rangeOfString:@": "];
        NSString *body0 = c0.location != NSNotFound ? [t0 substringFromIndex:NSMaxRange(c0)] : t0;
        if ([TFTTranslateText(body0) isEqualToString:body0]) allVi = NO;
        NSRange c = [t rangeOfString:@": "];
        UIView *box = [UIView new];
        box.backgroundColor = [UIColor colorWithRed:0.12 green:0.13 blue:0.18 alpha:1];
        box.layer.cornerRadius = 14;
        box.layer.cornerCurve = kCACornerCurveContinuous;
        UILabel *head = [self label:MAX(15, _fs - 2) weight:UIFontWeightHeavy color:[UIColor colorWithRed:0.55 green:0.75 blue:1 alpha:1]];
        head.text = c.location != NSNotFound ? [t substringToIndex:c.location] : @"";
        UILabel *body = [self label:MAX(15, _fs - 3) weight:UIFontWeightRegular color:UIColor.labelColor];
        body.text = c.location != NSNotFound ? [t substringFromIndex:NSMaxRange(c)] : t;
        UIStackView *v = [[UIStackView alloc] initWithArrangedSubviews:@[head, body]];
        v.axis = UILayoutConstraintAxisVertical;
        v.spacing = 4;
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [box addSubview:v];
        [NSLayoutConstraint activateConstraints:@[
            [v.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:14],
            [v.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-14],
            [v.topAnchor constraintEqualToAnchor:box.topAnchor constant:12],
            [v.bottomAnchor constraintEqualToAnchor:box.bottomAnchor constant:-12],
        ]];
        [_academyTips addArrangedSubview:box];
    }
    _academySrc.text = (allVi || TFTIsEnglish()) ? TFTL(@"Nguồn: tftacademy.com", @"Source: tftacademy.com")
                                                 : TFTL(@"Đang dịch sang tiếng Việt…", @"Translating…");
}

- (void)closeTapped { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)followTapped:(UIBarButtonItem *)item {
    [NSNotificationCenter.defaultCenter postNotificationName:TFTFollowCompNotification object:_comp];
    item.title = TFTL(@"✓ Đang theo", @"✓ Following");
}

- (NSAttributedString *)spaced:(NSAttributedString *)a {
    NSMutableAttributedString *m = [a mutableCopy];
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
    ps.lineSpacing = 3;
    ps.paragraphSpacing = 7;
    [m addAttribute:NSParagraphStyleAttributeName value:ps range:NSMakeRange(0, m.length)];
    return m;
}

- (void)levelChanged {
    _level = _levelSeg.selectedSegmentIndex + 5;
    for (UIView *v in @[_hex, _grid, _tips, _levelInfo, _adviceLabel]) {
        CATransition *fade = [CATransition animation];
        fade.type = kCATransitionFade;
        fade.duration = 0.28;
        [v.layer addAnimation:fade forKey:@"fade"];
    }
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [NSNotificationCenter.defaultCenter postNotificationName:TFTLevelChangedNotification object:nil userInfo:@{@"level": @(_level)}];
    _aiText.text = @"";
    [self reloadGuide];
}

- (void)reloadGuide {
    NSArray *board = [_guide boardForLevel:_level];
    NSArray *prev = [_guide boardForLevel:_level - 1];
    NSMutableSet *prevNames = [NSMutableSet set], *added = [NSMutableSet set];
    for (TFTMetaUnit *u in prev) [prevNames addObject:u.name];
    for (TFTMetaUnit *u in board) if (![prevNames containsObject:u.name]) [added addObject:u.name];
    _grid.highlightNames = _level > 5 ? added : nil;
    _grid.units = board;
    _hex.units = board;
    _adviceLabel.attributedText = [self spaced:TFTRichText([TFTMetaAdvice(_comp, _guide, _level, TFTGlobalInputText ?: @"") componentsJoinedByString:@"\n"],
                                                      _adviceLabel.font, [UIColor colorWithRed:0.98 green:0.86 blue:0.55 alpha:1])];

    NSMutableArray *info = [NSMutableArray array];
    NSString *when = _guide.timing[@(_level)];
    if (when.length) [info addObject:[NSString stringWithFormat:TFTL(@"Lên Lv%ld ở vòng %@", @"Hit Lv%ld at %@"), (long)_level, when]];
    if (_guide.rollLevel) [info addObject:[NSString stringWithFormat:TFTL(@"Roll chính ở Lv%ld", @"Main roll at Lv%ld"), (long)_guide.rollLevel]];
    if (_level == _guide.rollLevel) [info addObject:TFTL(@"CẤP ROLL", @"ROLL LEVEL")];
    _levelInfo.text = [info componentsJoinedByString:@" · "];
    _tips.attributedText = [self spaced:TFTRichText(TFTLevelTips(_comp, _guide, _level), _tips.font, UIColor.labelColor)];
    _noteLabel.text = _guide.note;

    UIButtonConfiguration *c = _aiButton.configuration;
    c.title = _aiBusy ? TFTL(@"AI đang nghĩ…", @"AI is thinking…") : [NSString stringWithFormat:TFTL(@"Hỏi AI cách đánh Lv%ld", @"Ask AI how to play Lv%ld"), (long)_level];
    c.showsActivityIndicator = _aiBusy;
    c.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *in) {
        NSMutableDictionary *m = [in mutableCopy];
        m[NSFontAttributeName] = TFTRoundedFont(MIN(21, self->_fs), UIFontWeightBold);
        return m;
    };
    _aiButton.configuration = c;
    [self buildAugments];
    [self buildRounds];
}

- (void)buildRounds {
    for (UIView *v in _roundBox.arrangedSubviews) { [_roundBox removeArrangedSubview:v]; [v removeFromSuperview]; }
    NSDictionary *colors = @{@"carousel": [UIColor colorWithRed:1 green:0.7 blue:0.35 alpha:1],
                             @"augment": [UIColor colorWithRed:0.72 green:0.56 blue:1 alpha:1],
                             @"roll": [UIColor colorWithRed:1 green:0.42 blue:0.35 alpha:1],
                             @"level": [UIColor colorWithRed:0.4 green:0.75 blue:1 alpha:1],
                             @"tip": [UIColor colorWithWhite:0.7 alpha:1]};
    for (NSDictionary *r in TFTRoundPlan(_comp, _guide)) {
        UILabel *badge = [self label:MAX(14, _fs - 4) weight:UIFontWeightHeavy color:UIColor.blackColor];
        badge.text = r[@"round"];
        badge.textAlignment = NSTextAlignmentCenter;
        badge.backgroundColor = colors[r[@"kind"]] ?: UIColor.systemGrayColor;
        badge.layer.cornerRadius = 8;
        badge.clipsToBounds = YES;
        [badge.widthAnchor constraintEqualToConstant:52].active = YES;
        [badge.heightAnchor constraintEqualToConstant:30].active = YES;
        [badge setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        UILabel *txt = [self label:MAX(14, _fs - 4) weight:UIFontWeightMedium color:UIColor.labelColor];
        txt.attributedText = TFTRichText(r[@"text"], txt.font, UIColor.labelColor);
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[badge, txt]];
        row.spacing = 10;
        row.alignment = UIStackViewAlignmentTop;
        [_roundBox addArrangedSubview:row];
    }
    for (UIView *v in _carouselBox.arrangedSubviews) { [_carouselBox removeArrangedSubview:v]; [v removeFromSuperview]; }
    NSArray *picks = TFTCarouselPriority(_comp);
    if (!picks.count) {
        UILabel *l = [self label:MAX(14, _fs - 4) weight:UIFontWeightRegular color:UIColor.secondaryLabelColor];
        l.text = TFTL(@"Chưa có dữ liệu đồ thành phần — bấm Cập nhật meta.", @"No component data yet — tap Update meta.");
        [_carouselBox addArrangedSubview:l];
    }
    for (NSUInteger i = 0; i < MIN((NSUInteger)6, picks.count); i++) {
        TFTCarouselPick *p = picks[i];
        UIImageView *iv = [UIImageView new];
        iv.layer.cornerRadius = 8;
        iv.layer.cornerCurve = kCACornerCurveContinuous;
        iv.clipsToBounds = YES;
        iv.backgroundColor = [UIColor colorWithWhite:0.15 alpha:1];
        [iv.widthAnchor constraintEqualToConstant:44].active = YES;
        [iv.heightAnchor constraintEqualToConstant:44].active = YES;
        [TFTImageLoader loadURL:p.component.imageURL into:iv];
        UILabel *name = [self label:MAX(15, _fs - 3) weight:UIFontWeightBold color:UIColor.labelColor];
        name.text = [NSString stringWithFormat:@"%lu. %@%@", (unsigned long)i + 1, p.component.name,
                     p.count > 1 ? [NSString stringWithFormat:@"  ×%ld", (long)p.count] : @""];
        UILabel *forL = [self label:MAX(12, _fs - 6) weight:UIFontWeightRegular color:UIColor.secondaryLabelColor];
        forL.text = [NSString stringWithFormat:TFTL(@"Cho: %@", @"For: %@"), p.forUnits];
        UIStackView *col = [[UIStackView alloc] initWithArrangedSubviews:@[name, forL]];
        col.axis = UILayoutConstraintAxisVertical;
        col.spacing = 2;
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[iv, col]];
        row.spacing = 10;
        row.alignment = UIStackViewAlignmentCenter;
        [_carouselBox addArrangedSubview:row];
    }
}

static UIColor *RarityColor(NSString *r) {
    if ([r isEqualToString:@"Prismatic"]) return [UIColor colorWithRed:0.80 green:0.55 blue:1.00 alpha:1];
    if ([r isEqualToString:@"Gold"]) return [UIColor colorWithRed:0.98 green:0.76 blue:0.30 alpha:1];
    if ([r isEqualToString:@"Silver"]) return [UIColor colorWithRed:0.76 green:0.80 blue:0.86 alpha:1];
    return [UIColor colorWithWhite:0.6 alpha:1];
}

static NSString *RarityName(NSString *r) {
    if ([r isEqualToString:@"Prismatic"]) return TFTL(@"Kim cương", @"Prismatic");
    if ([r isEqualToString:@"Gold"]) return TFTL(@"Vàng", @"Gold");
    if ([r isEqualToString:@"Silver"]) return TFTL(@"Bạc", @"Silver");
    return TFTL(@"Khác", @"Other");
}

- (UIView *)pill:(NSString *)text color:(UIColor *)c {
    UILabel *l = [UILabel new];
    l.text = [NSString stringWithFormat:@"  %@  ", text];
    l.font = TFTRoundedFont(12, UIFontWeightHeavy);
    l.textColor = [UIColor colorWithRed:0.06 green:0.07 blue:0.1 alpha:1];
    l.backgroundColor = c;
    l.layer.cornerRadius = 9;
    l.clipsToBounds = YES;
    [l.heightAnchor constraintEqualToConstant:18].active = YES;
    [l setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    return l;
}

- (UIView *)augmentRow:(TFTMetaItem *)a general:(BOOL)general {
    UIColor *rc = RarityColor(a.rarity);
    UIImageView *iv = [UIImageView new];
    iv.contentMode = UIViewContentModeScaleAspectFit;
    iv.layer.cornerRadius = 12;
    iv.layer.cornerCurve = kCACornerCurveContinuous;
    iv.layer.borderWidth = 1.5;
    iv.layer.borderColor = [rc colorWithAlphaComponent:0.9].CGColor;
    iv.clipsToBounds = YES;
    iv.backgroundColor = [UIColor colorWithRed:0.08 green:0.09 blue:0.13 alpha:1];
    [iv.widthAnchor constraintEqualToConstant:48].active = YES;
    [iv.heightAnchor constraintEqualToConstant:48].active = YES;
    [TFTImageLoader loadURL:a.imageURL into:iv];

    UILabel *name = [self label:MAX(15, _fs - 2) weight:UIFontWeightBold color:UIColor.labelColor];
    name.text = a.name;
    name.numberOfLines = 1;
    name.adjustsFontSizeToFitWidth = YES;
    name.minimumScaleFactor = 0.75;
    NSMutableArray *tags = [NSMutableArray arrayWithObject:[self pill:RarityName(a.rarity) color:rc]];
    if (a.tier.length) [tags addObject:[self pill:a.tier color:TFTTierColor(a.tier)]];
    if (general) [tags addObject:[self pill:TFTL(@"Chung", @"General") color:[UIColor colorWithWhite:0.45 alpha:1]]];
    [tags addObject:[UIView new]];
    UIStackView *tagRow = [[UIStackView alloc] initWithArrangedSubviews:tags];
    tagRow.spacing = 6;
    UILabel *desc = [self label:MAX(13, _fs - 5) weight:UIFontWeightRegular color:UIColor.secondaryLabelColor];
    desc.text = a.desc.length ? a.desc : TFTL(@"(chưa có mô tả)", @"(no description)");
    desc.numberOfLines = 0;
    UIStackView *txt = [[UIStackView alloc] initWithArrangedSubviews:@[name, tagRow, desc]];
    txt.axis = UILayoutConstraintAxisVertical;
    txt.spacing = 4;
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[iv, txt]];
    row.spacing = 12;
    row.alignment = UIStackViewAlignmentTop;
    UIView *card = [UIView new];
    card.backgroundColor = [UIColor colorWithRed:0.09 green:0.10 blue:0.15 alpha:1];
    card.layer.cornerRadius = 14;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.borderWidth = 1;
    card.layer.borderColor = [rc colorWithAlphaComponent:0.22].CGColor;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:row];
    [NSLayoutConstraint activateConstraints:@[
        [row.topAnchor constraintEqualToAnchor:card.topAnchor constant:10],
        [row.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-10],
        [row.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:10],
        [row.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-10],
    ]];
    return card;
}

// Lõi chia theo bậc Kim cương / Vàng / Bạc: lõi hợp đội trước, thiếu thì bổ sung lõi mạnh chung.
- (void)buildAugments {
    for (UIView *v in _augBox.arrangedSubviews) { [_augBox removeArrangedSubview:v]; [v removeFromSuperview]; }
    NSMutableDictionary<NSString *, NSMutableArray *> *groups = [NSMutableDictionary dictionary];
    NSMutableSet *seen = [NSMutableSet set];
    for (TFTMetaItem *a in _guide.augments) {
        NSString *r = a.rarity.length ? a.rarity : @"Other";
        if (!groups[r]) groups[r] = [NSMutableArray array];
        [groups[r] addObject:@[a, @NO]];
        [seen addObject:a.key.lowercaseString ?: @""];
    }
    for (TFTMetaItem *a in _guide.generalAugments) {
        NSString *r = a.rarity.length ? a.rarity : @"Other";
        if ([seen containsObject:a.key.lowercaseString ?: @""]) continue;
        if (!groups[r]) groups[r] = [NSMutableArray array];
        if (groups[r].count >= 4) continue;
        [groups[r] addObject:@[a, @YES]];
    }
    BOOL any = NO;
    for (NSString *r in @[@"Prismatic", @"Gold", @"Silver", @"Other"]) {
        NSArray *list = groups[r];
        if (!list.count) continue;
        any = YES;
        UILabel *h = [self label:MAX(14, _fs - 3) weight:UIFontWeightHeavy color:RarityColor(r)];
        h.text = [RarityName(r) uppercaseString];
        [_augBox addArrangedSubview:h];
        for (NSArray *pair in list) [_augBox addArrangedSubview:[self augmentRow:pair[0] general:[pair[1] boolValue]]];
    }
    if (!any) {
        UILabel *l = [self label:MAX(14, _fs - 4) weight:UIFontWeightRegular color:UIColor.secondaryLabelColor];
        l.text = TFTL(@"Chưa có dữ liệu lõi cho đội này.", @"No augment data for this comp yet.");
        [_augBox addArrangedSubview:l];
    }
    [self buildUnlocks];
}

// Mở khoá tướng: tướng trong đội có điều kiện mở khoá.
- (void)buildUnlocks {
    for (UIView *v in _unlockBox.arrangedSubviews) { [_unlockBox removeArrangedSubview:v]; [v removeFromSuperview]; }
    NSMutableArray *units = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    NSMutableArray *all = [NSMutableArray arrayWithArray:_comp.units ?: @[]];
    for (NSNumber *L in @[@5, @6, @7, @8, @9, @10]) [all addObjectsFromArray:[_guide boardForLevel:L.integerValue]];
    for (TFTMetaUnit *u in all) {
        if (!u.unlock.length || [seen containsObject:u.name]) continue;
        [seen addObject:u.name];
        [units addObject:u];
    }
    _unlockTitle.hidden = units.count == 0;
    _unlockBox.hidden = units.count == 0;
    for (TFTMetaUnit *u in units) {
        UIImageView *por = [UIImageView new];
        por.contentMode = UIViewContentModeScaleAspectFill;
        por.clipsToBounds = YES;
        por.layer.cornerRadius = 10;
        por.layer.cornerCurve = kCACornerCurveContinuous;
        por.layer.borderWidth = 2;
        por.layer.borderColor = TFTCostColor(u.cost).CGColor;
        [por.widthAnchor constraintEqualToConstant:44].active = YES;
        [por.heightAnchor constraintEqualToConstant:44].active = YES;
        [TFTImageLoader loadURL:u.imageURL into:por];
        UILabel *name = [self label:MAX(15, _fs - 2) weight:UIFontWeightBold color:UIColor.labelColor];
        name.text = u.name;
        UILabel *cond = [self label:MAX(13, _fs - 5) weight:UIFontWeightRegular color:UIColor.secondaryLabelColor];
        cond.text = u.unlock;
        UIStackView *col = [[UIStackView alloc] initWithArrangedSubviews:@[name, cond]];
        col.axis = UILayoutConstraintAxisVertical;
        col.spacing = 2;
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[por, col]];
        row.spacing = 12;
        row.alignment = UIStackViewAlignmentTop;
        [_unlockBox addArrangedSubview:row];
    }
}

- (void)buildItems {
    for (TFTMetaUnit *u in Carries(_comp)) {
        UIImageView *por = [UIImageView new];
        por.contentMode = UIViewContentModeScaleAspectFill;
        por.clipsToBounds = YES;
        por.layer.cornerRadius = 8;
        por.layer.borderWidth = 2.5;
        por.layer.borderColor = TFTCostColor(u.cost).CGColor;
        [por.widthAnchor constraintEqualToConstant:52].active = YES;
        [por.heightAnchor constraintEqualToConstant:52].active = YES;
        [TFTImageLoader loadURL:u.imageURL into:por];
        UIStackView *icons = [UIStackView new];
        icons.spacing = 4;
        NSMutableArray *names = [NSMutableArray array];
        for (TFTMetaItem *it in u.items) {
            UIImageView *iv = [UIImageView new];
            iv.layer.cornerRadius = 5;
            iv.clipsToBounds = YES;
            [iv.widthAnchor constraintEqualToConstant:30].active = YES;
            [iv.heightAnchor constraintEqualToConstant:30].active = YES;
            [TFTImageLoader loadURL:it.imageURL into:iv];
            [icons addArrangedSubview:iv];
            [names addObject:it.name];
        }
        [icons addArrangedSubview:[UIView new]];
        UILabel *title = [self label:MAX(15, _fs - 3) weight:UIFontWeightBold color:UIColor.labelColor];
        title.text = u.name;
        UILabel *list = [self label:MAX(13, _fs - 6) weight:UIFontWeightRegular color:UIColor.secondaryLabelColor];
        list.text = [names componentsJoinedByString:@" · "];
        UIStackView *col = [[UIStackView alloc] initWithArrangedSubviews:@[title, icons, list]];
        col.axis = UILayoutConstraintAxisVertical;
        col.spacing = 4;
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[por, col]];
        row.spacing = 10;
        row.alignment = UIStackViewAlignmentTop;
        [_itemBox addArrangedSubview:row];
    }
}

- (void)askAI {
    if (_aiBusy) return;
    if (!TFTGlobalAskAI) {
        _aiText.text = TFTL(@"Model AI chưa sẵn sàng. Mở tab “HUD & AI” để tải model.", @"The AI model isn't ready. Open the “HUD & AI” tab to load it.");
        return;
    }
    _aiBusy = YES;
    _aiText.text = TFTL(@"Đang nghĩ…", @"Thinking…");
    [self reloadGuide];
    __weak typeof(self) weakSelf = self;
    TFTGlobalAskAI(TFTLevelPrompt(_comp, _guide, _level), ^(NSString *text, BOOL done) {
        typeof(self) me = weakSelf;
        if (!me) return;
        if (text.length) me->_aiText.text = text;
        if (done) { me->_aiBusy = NO; [me reloadGuide]; }
    });
}
@end


#pragma mark - Game state panel

static NSArray<NSString *> *AllRounds(void) {
    static NSArray *r;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *a = [NSMutableArray array];
        for (int i = 1; i <= 4; i++) [a addObject:[NSString stringWithFormat:@"1-%d", i]];
        for (int st = 2; st <= 7; st++) for (int i = 1; i <= 7; i++) [a addObject:[NSString stringWithFormat:@"%d-%d", st, i]];
        r = a;
    });
    return r;
}

@implementation TFTGameStatePanel {
    UILabel *_roundL, *_levelL, *_goldL, *_hpL;
    UISegmentedControl *_listSeg;
    UIView *_unitsBox;
    NSLayoutConstraint *_unitsH;
    NSArray<TFTMetaUnit *> *_units;
    NSMutableDictionary<NSString *, NSNumber *> *_board, *_bench, *_shop;   // tên → sao (shop: 1)
    CGFloat _laidW;
    BOOL _hasLive;   // đã có số liệu từ Live trong lần mở app này
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
        NSDictionary *st = [ud dictionaryForKey:@"quickState"];
        _stageIndex = st ? [st[@"r"] integerValue] : [AllRounds() indexOfObject:@"2-1"];
        _level = st ? [st[@"l"] integerValue] : 4;
        _gold = st ? [st[@"g"] integerValue] : 10;
        _hp = st ? [st[@"h"] integerValue] : 100;
        _board = [st[@"b"] mutableCopy] ?: [NSMutableDictionary dictionary];
        _bench = [st[@"c"] mutableCopy] ?: [NSMutableDictionary dictionary];
        _shop = [st[@"s"] mutableCopy] ?: [NSMutableDictionary dictionary];

        self.backgroundColor = [UIColor colorWithRed:0.11 green:0.11 blue:0.15 alpha:1];
        self.layer.cornerRadius = 14;
        self.layer.cornerCurve = kCACornerCurveContinuous;

        UIStackView *col = [UIStackView new];
        col.axis = UILayoutConstraintAxisVertical;
        col.spacing = 10;
        col.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:col];
        [NSLayoutConstraint activateConstraints:@[
            [col.topAnchor constraintEqualToAnchor:self.topAnchor constant:12],
            [col.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-12],
            [col.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:12],
            [col.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12],
        ]];
        // Không nhập tay: vòng, cấp, vàng chỉ hiển thị số Live đọc từ màn hình game.
        UIStackView *r1 = [self rowWith:@[[self readout:TFTL(@"Vòng", @"Round") label:&_roundL],
                                          [self readout:TFTL(@"Cấp", @"Level") label:&_levelL],
                                          [self readout:TFTL(@"Vàng", @"Gold") label:&_goldL]]];
        [col addArrangedSubview:r1];

        _listSeg = [[UISegmentedControl alloc] initWithItems:@[TFTL(@"Trên sàn", @"Board"), TFTL(@"Hàng chờ", @"Bench"), @"Shop"]];
        _listSeg.selectedSegmentIndex = 0;
        [_listSeg setTitleTextAttributes:@{NSFontAttributeName: TFTRoundedFont(14, UIFontWeightSemibold)} forState:UIControlStateNormal];
        [_listSeg addTarget:self action:@selector(listChanged) forControlEvents:UIControlEventValueChanged];
        [col addArrangedSubview:_listSeg];
        UILabel *hint = [UILabel new];
        hint.text = TFTL(@"Chạm ảnh để thêm/bỏ · giữ lâu để đổi sao", @"Tap to add/remove · long-press to change stars");
        hint.font = TFTRoundedFont(12, UIFontWeightRegular);
        hint.textColor = [UIColor colorWithWhite:0.55 alpha:1];
        [col addArrangedSubview:hint];
        _unitsBox = [UIView new];
        _unitsH = [_unitsBox.heightAnchor constraintEqualToConstant:10];
        _unitsH.active = YES;
        [col addArrangedSubview:_unitsBox];
        [self refreshLabels];
    }
    return self;
}

- (UIStackView *)rowWith:(NSArray *)views {
    UIStackView *r = [[UIStackView alloc] initWithArrangedSubviews:views];
    r.distribution = UIStackViewDistributionFillEqually;
    r.spacing = 10;
    return r;
}

- (UIButton *)miniButton:(NSString *)title action:(SEL)sel {
    UIButtonConfiguration *c = [UIButtonConfiguration grayButtonConfiguration];
    c.title = title;
    c.cornerStyle = UIButtonConfigurationCornerStyleMedium;
    c.contentInsets = NSDirectionalEdgeInsetsMake(6, 6, 6, 6);
    c.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *in) {
        NSMutableDictionary *m = [in mutableCopy];
        m[NSFontAttributeName] = TFTRoundedFont(15, UIFontWeightBold);
        return m;
    };
    UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:nil];
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    TFTAddPressAnimation(b);
    [b.widthAnchor constraintGreaterThanOrEqualToConstant:34].active = YES;
    return b;
}

- (UIView *)readout:(NSString *)title label:(UILabel *__strong *)outLabel {
    UILabel *t = [UILabel new];
    t.text = title;
    t.font = TFTRoundedFont(12, UIFontWeightSemibold);
    t.textColor = [UIColor colorWithWhite:0.6 alpha:1];
    t.textAlignment = NSTextAlignmentCenter;
    UILabel *v = [UILabel new];
    v.font = TFTRoundedFont(22, UIFontWeightBold);
    v.textColor = UIColor.whiteColor;
    v.textAlignment = NSTextAlignmentCenter;
    *outLabel = v;
    UIStackView *c = [[UIStackView alloc] initWithArrangedSubviews:@[t, v]];
    c.axis = UILayoutConstraintAxisVertical;
    c.spacing = 2;
    c.layoutMargins = UIEdgeInsetsMake(8, 6, 8, 6);
    c.layoutMarginsRelativeArrangement = YES;
    c.backgroundColor = [UIColor colorWithWhite:1 alpha:0.05];
    c.layer.cornerRadius = 10;
    return c;
}

- (UIView *)stepper:(NSString *)title label:(UILabel *__strong *)outLabel minus:(SEL)minus plus:(SEL)plus minus10:(SEL)m10 plus10:(SEL)p10 {
    UILabel *t = [UILabel new];
    t.text = title;
    t.font = TFTRoundedFont(12, UIFontWeightSemibold);
    t.textColor = [UIColor colorWithWhite:0.6 alpha:1];
    UILabel *v = [UILabel new];
    v.font = TFTRoundedFont(20, UIFontWeightBold);
    v.textColor = UIColor.whiteColor;
    v.textAlignment = NSTextAlignmentCenter;
    [v setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    *outLabel = v;
    NSMutableArray *items = [NSMutableArray array];
    if (m10) [items addObject:[self miniButton:@"−10" action:m10]];
    [items addObject:[self miniButton:@"−" action:minus]];
    [items addObject:v];
    [items addObject:[self miniButton:@"+" action:plus]];
    if (p10) [items addObject:[self miniButton:@"+10" action:p10]];
    UIStackView *ctl = [[UIStackView alloc] initWithArrangedSubviews:items];
    ctl.spacing = 4;
    ctl.alignment = UIStackViewAlignmentCenter;
    UIStackView *c = [[UIStackView alloc] initWithArrangedSubviews:@[t, ctl]];
    c.axis = UILayoutConstraintAxisVertical;
    c.spacing = 4;
    return c;
}

- (NSString *)round { NSArray *r = AllRounds(); return r[MIN(MAX(0, _stageIndex), (NSInteger)r.count - 1)]; }

- (void)changed {
    [self refreshLabels];
    [self save];
    [[UISelectionFeedbackGenerator new] selectionChanged];
    if (self.onChange) self.onChange();
}
- (void)roundUp { _stageIndex = MIN(_stageIndex + 1, (NSInteger)AllRounds().count - 1); [self changed]; }
- (void)roundDown { _stageIndex = MAX(0, _stageIndex - 1); [self changed]; }
- (void)levelUp { _level = MIN(10, _level + 1); [self changed]; }
- (void)levelDown { _level = MAX(1, _level - 1); [self changed]; }
- (void)goldUp { _gold = MIN(200, _gold + 1); [self changed]; }
- (void)goldDown { _gold = MAX(0, _gold - 1); [self changed]; }
- (void)goldUp10 { _gold = MIN(200, _gold + 10); [self changed]; }
- (void)goldDown10 { _gold = MAX(0, _gold - 10); [self changed]; }
- (void)hpUp { _hp = MIN(100, _hp + 5); [self changed]; }
- (void)hpDown { _hp = MAX(0, _hp - 5); [self changed]; }

- (void)refreshLabels {
    _roundL.text = _hasLive ? [self round] : @"—";
    _levelL.text = _hasLive ? [NSString stringWithFormat:@"%ld", (long)_level] : @"—";
    _goldL.text = _hasLive ? [NSString stringWithFormat:@"%ld", (long)_gold] : @"—";
    _hpL.text = [NSString stringWithFormat:@"%ld", (long)_hp];
}

- (BOOL)applyScreenRound:(NSString *)round gold:(NSInteger)gold level:(NSInteger)level {
    BOOL ch = NO;
    if (round.length) {
        NSUInteger i = [AllRounds() indexOfObject:round];
        if (i != NSNotFound && (NSInteger)i != _stageIndex) { _stageIndex = i; ch = YES; }
    }
    if (gold >= 0 && gold <= 300 && gold != _gold) { _gold = gold; ch = YES; }
    if (level >= 1 && level <= 10 && level != _level) { _level = level; ch = YES; }
    if (ch) { [self refreshLabels]; [self save]; if (self.onChange) self.onChange(); }
    return ch;
}

- (void)setLiveActive:(BOOL)on {
    if (on == _hasLive) return;
    _hasLive = on;
    [self refreshLabels];
}

- (BOOL)applyScreenShop:(NSArray<NSString *> *)names {
    NSMutableDictionary *n = [NSMutableDictionary dictionary];
    for (NSString *x in names) n[x] = @1;
    if ([n isEqualToDictionary:_shop]) return NO;
    _shop = n;
    [self save];
    if (_listSeg.selectedSegmentIndex == 2) [self setNeedsLayout];
    if (self.onChange) self.onChange();
    return YES;
}

- (void)save {
    [NSUserDefaults.standardUserDefaults setObject:@{@"r": @(_stageIndex), @"l": @(_level), @"g": @(_gold), @"h": @(_hp),
                                                     @"b": _board, @"c": _bench, @"s": _shop} forKey:@"quickState"];
}

- (NSMutableDictionary *)currentList {
    return _listSeg.selectedSegmentIndex == 0 ? _board : (_listSeg.selectedSegmentIndex == 1 ? _bench : _shop);
}

- (void)listChanged { _laidW = 0; [self setNeedsLayout]; }

- (void)setUnits:(NSArray<TFTMetaUnit *> *)units {
    NSMutableArray *u = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (TFTMetaUnit *x in units) if (x.name.length && ![seen containsObject:x.name]) { [seen addObject:x.name]; [u addObject:x]; }
    [u sortUsingComparator:^NSComparisonResult(TFTMetaUnit *a, TFTMetaUnit *b) {
        return a.cost < b.cost ? NSOrderedAscending : (a.cost > b.cost ? NSOrderedDescending : [a.name compare:b.name]);
    }];
    _units = u;
    _laidW = 0;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = _unitsBox.bounds.size.width;
    if (w <= 0 || w == _laidW) return;
    _laidW = w;
    for (UIView *v in _unitsBox.subviews) [v removeFromSuperview];
    NSUInteger n = _units.count;
    if (!n) { _unitsH.constant = 0; return; }
    CGFloat side = 46, gap = 6;
    NSUInteger perRow = MAX(1, (NSUInteger)floor((w + gap) / (side + gap)));
    side = floor((w - gap * (perRow - 1)) / perRow);
    NSDictionary *list = [self currentList];
    for (NSUInteger i = 0; i < n; i++) {
        TFTMetaUnit *u = _units[i];
        NSUInteger r = i / perRow, c = i % perRow;
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(c * (side + gap), r * (side + 18 + gap), side, side + 18);
        b.tag = (NSInteger)i;
        UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, side, side)];
        iv.contentMode = UIViewContentModeScaleAspectFill;
        iv.clipsToBounds = YES;
        iv.layer.cornerRadius = 10;
        iv.layer.cornerCurve = kCACornerCurveContinuous;
        NSInteger stars = [list[u.name] integerValue];
        BOOL on = stars > 0;
        iv.layer.borderWidth = on ? 2.5 : 1;
        iv.layer.borderColor = on ? TFTCostColor(u.cost).CGColor : [UIColor colorWithWhite:1 alpha:0.12].CGColor;
        iv.alpha = on ? 1 : 0.45;
        iv.userInteractionEnabled = NO;
        [TFTImageLoader loadURL:u.imageURL into:iv];
        [b addSubview:iv];
        UILabel *nm = [[UILabel alloc] initWithFrame:CGRectMake(-3, side + 1, side + 6, 16)];
        nm.text = on && _listSeg.selectedSegmentIndex != 2 ? [NSString stringWithFormat:@"%@ %@", u.name, [@"" stringByPaddingToLength:MIN(3, stars) withString:@"★" startingAtIndex:0]] : u.name;
        nm.font = TFTRoundedFont(10, on ? UIFontWeightBold : UIFontWeightRegular);
        nm.textColor = on ? UIColor.whiteColor : [UIColor colorWithWhite:0.55 alpha:1];
        nm.textAlignment = NSTextAlignmentCenter;
        nm.adjustsFontSizeToFitWidth = YES;
        nm.minimumScaleFactor = 0.6;
        [b addSubview:nm];
        [b addTarget:self action:@selector(unitTapped:) forControlEvents:UIControlEventTouchUpInside];
        [b addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(unitLongPressed:)]];
        TFTAddPressAnimation(b);
        [_unitsBox addSubview:b];
    }
    NSUInteger rows = (n + perRow - 1) / perRow;
    _unitsH.constant = rows * (side + 18) + (rows - 1) * gap;
}

- (void)unitTapped:(UIButton *)b {
    TFTMetaUnit *u = _units[(NSUInteger)b.tag];
    NSMutableDictionary *list = [self currentList];
    if (list[u.name]) [list removeObjectForKey:u.name];
    else {
        list[u.name] = @1;
        // một tướng không thể vừa trên sàn vừa ở hàng chờ
        if (list == _board) [_bench removeObjectForKey:u.name];
        if (list == _bench) [_board removeObjectForKey:u.name];
    }
    _laidW = 0;
    [self setNeedsLayout];
    [self changed];
}

- (void)unitLongPressed:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    TFTMetaUnit *u = _units[(NSUInteger)g.view.tag];
    NSMutableDictionary *list = [self currentList];
    if (list == _shop) return;
    NSInteger st = [list[u.name] integerValue];
    list[u.name] = @(st >= 3 ? 1 : st + 1);
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    _laidW = 0;
    [self setNeedsLayout];
    [self changed];
}

static NSString *ListText(NSDictionary *d, BOOL stars) {
    NSMutableArray *a = [NSMutableArray array];
    for (NSString *k in [d.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        [a addObject:stars ? [NSString stringWithFormat:@"%@ %ld★", k, (long)[d[k] integerValue]] : k];
    }
    return a.count ? [a componentsJoinedByString:@", "] : @"(không)";
}

- (NSString *)stateTextWithComp:(TFTMetaComp *)comp {
    NSMutableString *t = [NSMutableString string];
    [t appendFormat:@"Kế hoạch vòng chuẩn bị: tiết kiệm/lên cấp/roll, mua tướng nào trong shop, bán tướng nào ở hàng chờ.\n"];
    [t appendFormat:@"Vòng %@. Level %ld, vàng %ld, máu %ld, ra sân tối đa %ld.\n", [self round], (long)_level, (long)_gold, (long)_hp, (long)_level];
    if (comp) {
        NSMutableArray *n = [NSMutableArray array];
        for (TFTMetaUnit *u in comp.units) [n addObject:u.name];
        [t appendFormat:@"Đội meta: %@ (%@).\n", comp.name, [n componentsJoinedByString:@", "]];
    }
    [t appendFormat:@"Trên sàn: %@.\n", ListText(_board, YES)];
    [t appendFormat:@"Hàng chờ: %@.\n", ListText(_bench, YES)];
    [t appendFormat:@"Shop: %@.", ListText(_shop, NO)];
    return t;
}
@end

#pragma mark - Floating bubble

@implementation TFTFloatingBubble {
    CGPoint _start;
}

// Biểu tượng nút nổi: khiên lục giác vàng + ngôi sao, giống icon app.
+ (UIImage *)bubbleIcon {
    CGFloat S = 40;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(S, S)];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        (void)ctx;
        CGFloat c = S / 2, R = S * 0.46;
        UIBezierPath *hex = [UIBezierPath bezierPath];
        for (int k = 0; k < 6; k++) {
            CGFloat a = (CGFloat)(-M_PI_2 + k * M_PI / 3);
            CGPoint p = CGPointMake(c + R * cos(a), c + R * sin(a));
            if (k == 0) [hex moveToPoint:p]; else [hex addLineToPoint:p];
        }
        [hex closePath];
        hex.lineWidth = 3;
        hex.lineJoinStyle = kCGLineJoinRound;
        [[UIColor colorWithRed:1 green:0.82 blue:0.4 alpha:1] setStroke];
        [hex stroke];
        UIBezierPath *star = [UIBezierPath bezierPath];
        for (int k = 0; k < 8; k++) {
            CGFloat a = (CGFloat)(-M_PI_2 + k * M_PI / 4);
            CGFloat rr = (k % 2 == 0) ? S * 0.3 : S * 0.075;
            CGPoint p = CGPointMake(c + rr * cos(a), c + rr * sin(a));
            if (k == 0) [star moveToPoint:p]; else [star addLineToPoint:p];
        }
        [star closePath];
        [UIColor.whiteColor setFill];
        [star fill];
    }];
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:CGRectMake(0, 0, 64, 64)])) {
        self.backgroundColor = UIColor.clearColor;
        self.layer.cornerRadius = 32;
        CAGradientLayer *grad = [CAGradientLayer layer];
        grad.frame = CGRectMake(0, 0, 64, 64);
        grad.cornerRadius = 32;
        grad.colors = @[(id)[UIColor colorWithRed:0.45 green:0.24 blue:0.95 alpha:0.96].CGColor,
                        (id)[UIColor colorWithRed:0.05 green:0.62 blue:0.85 alpha:0.96].CGColor];
        grad.startPoint = CGPointMake(0, 0);
        grad.endPoint = CGPointMake(1, 1);
        [self.layer addSublayer:grad];
        self.layer.borderWidth = 2;
        self.layer.borderColor = [UIColor colorWithRed:1 green:0.82 blue:0.4 alpha:0.95].CGColor;
        self.layer.shadowColor = UIColor.blackColor.CGColor;
        self.layer.shadowOpacity = 0.35;
        self.layer.shadowRadius = 6;
        self.layer.shadowOffset = CGSizeMake(0, 3);
        UIImageView *icon = [[UIImageView alloc] initWithImage:[TFTFloatingBubble bubbleIcon]];
        icon.center = CGPointMake(32, 32);
        [self addSubview:icon];
        self.layer.shadowColor = [UIColor colorWithRed:0.55 green:0.4 blue:1 alpha:1].CGColor;
        self.layer.shadowOpacity = 0.6;
        self.layer.shadowRadius = 10;
        self.layer.shadowOffset = CGSizeZero;
        CABasicAnimation *breath = [CABasicAnimation animationWithKeyPath:@"shadowRadius"];
        breath.fromValue = @6; breath.toValue = @14;
        breath.duration = 1.6; breath.autoreverses = YES; breath.repeatCount = HUGE_VALF;
        breath.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [self.layer addAnimation:breath forKey:@"breath"];
        self.isAccessibilityElement = YES;
        self.accessibilityLabel = TFTL(@"Mở Coach theo cấp", @"Open level coach");
        [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped)]];
        [self addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(panned:)]];
    }
    return self;
}

- (void)attachToWindow:(UIWindow *)window {
    if (self.superview == window) { [window bringSubviewToFront:self]; return; }
    [window addSubview:self];
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    CGFloat y = [ud doubleForKey:@"bubbleY"] ?: window.bounds.size.height * 0.62;
    BOOL left = [ud boolForKey:@"bubbleLeft"];
    self.center = CGPointMake(left ? 40 : window.bounds.size.width - 40, y);
    [self snap:NO];
}

- (void)tapped {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    [UIView animateWithDuration:0.1 animations:^{ self.transform = CGAffineTransformMakeScale(0.86, 0.86); } completion:^(BOOL f) {
        [UIView animateWithDuration:0.5 delay:0 usingSpringWithDamping:0.4 initialSpringVelocity:1 options:0
                         animations:^{ self.transform = CGAffineTransformIdentity; } completion:nil];
    }];
    if (self.onTap) self.onTap();
}

- (void)panned:(UIPanGestureRecognizer *)g {
    UIView *sv = self.superview;
    if (!sv) return;
    if (g.state == UIGestureRecognizerStateBegan) _start = self.center;
    CGPoint t = [g translationInView:sv];
    self.center = CGPointMake(_start.x + t.x, _start.y + t.y);
    if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) [self snap:YES];
}

- (void)snap:(BOOL)animated {
    UIView *sv = self.superview;
    if (!sv) return;
    UIEdgeInsets safe = sv.safeAreaInsets;
    CGFloat w = sv.bounds.size.width, h = sv.bounds.size.height;
    BOOL left = self.center.x < w / 2;
    CGFloat x = left ? 40 + safe.left : w - 40 - safe.right;
    CGFloat y = MIN(MAX(self.center.y, safe.top + 50), h - safe.bottom - 90);
    [NSUserDefaults.standardUserDefaults setDouble:y forKey:@"bubbleY"];
    [NSUserDefaults.standardUserDefaults setBool:left forKey:@"bubbleLeft"];
    void (^move)(void) = ^{ self.center = CGPointMake(x, y); };
    if (animated) [UIView animateWithDuration:0.25 delay:0 usingSpringWithDamping:0.8 initialSpringVelocity:0.5 options:0 animations:move completion:nil];
    else move();
}
@end
