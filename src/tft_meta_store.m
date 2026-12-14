#import "tft_meta_store.h"
#import "tft_cloud_ai.h"
#import "tft_lang.h"

NSString *const TFTMetaStoreDidUpdateNotification = @"TFTMetaStoreDidUpdateNotification";

static NSString *const kUA = @"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36";
static const NSTimeInterval kStaleAfter = 3 * 3600;

static NSString *Str(id v) {
    if ([v isKindOfClass:[NSString class]]) return v;
    if ([v isKindOfClass:[NSNumber class]]) return [v stringValue];
    return @"";
}
static NSArray *Arr(id v) { return [v isKindOfClass:[NSArray class]] ? v : @[]; }
static NSDictionary *Dict(id v) { return [v isKindOfClass:[NSDictionary class]] ? v : @{}; }

static NSString *PrettyKey(NSString *k) {
    NSMutableString *s = [NSMutableString string];
    for (NSUInteger i = 0; i < k.length; i++) {
        unichar ch = [k characterAtIndex:i];
        if (i > 0 && [NSCharacterSet.uppercaseLetterCharacterSet characterIsMember:ch] &&
            ![NSCharacterSet.uppercaseLetterCharacterSet characterIsMember:[k characterAtIndex:i - 1]]) {
            [s appendString:@" "];
        }
        [s appendFormat:@"%C", ch];
    }
    return [s stringByReplacingOccurrencesOfString:@"_" withString:@" "];
}


// Điền số vào mô tả lõi: <TFTCurveTable row="X" format="percent"/> → giá trị thật từ curveValues/effects.
static NSString *NumText(id v, BOOL percent) {
    if ([v isKindOfClass:[NSNumber class]]) {
        double d = [v doubleValue];
        if (percent && fabs(d) <= 5) d *= 100;
        NSString *t = (fabs(d - round(d)) < 0.01) ? [NSString stringWithFormat:@"%.0f", d] : [NSString stringWithFormat:@"%.1f", d];
        return percent ? [t stringByAppendingString:@"%"] : t;
    }
    if ([v isKindOfClass:[NSArray class]]) {
        NSMutableArray *parts = [NSMutableArray array];
        NSMutableSet *seen = [NSMutableSet set];
        for (id x0 in (NSArray *)v) {
            // MetaTFT: [[mốc, giá trị], …] → lấy giá trị
            id x = ([x0 isKindOfClass:[NSArray class]] && [x0 count] == 2) ? x0[1] : x0;
            NSString *t = NumText(x, percent);
            if (t.length && ![seen containsObject:t]) { [seen addObject:t]; [parts addObject:t]; }
        }
        return [parts componentsJoinedByString:@"/"];
    }
    if ([v isKindOfClass:[NSDictionary class]]) {
        for (NSString *k in @[@"value", @"values", @"Value", @"Values", @"1", @"0"]) if (((NSDictionary *)v)[k]) return NumText(((NSDictionary *)v)[k], percent);
        id first = [((NSDictionary *)v).allValues firstObject];
        return first ? NumText(first, percent) : @"";
    }
    if ([v isKindOfClass:[NSString class]]) return v;
    return @"";
}

static id FindKeyCI(NSDictionary *d, NSString *key) {
    if (![d isKindOfClass:[NSDictionary class]] || !key.length) return nil;
    if (d[key]) return d[key];
    for (NSString *k in d) if ([k caseInsensitiveCompare:key] == NSOrderedSame) return d[k];
    NSString *want = [[key lowercaseString] stringByReplacingOccurrencesOfString:@"_" withString:@""];
    for (NSString *k in d) if ([[[k lowercaseString] stringByReplacingOccurrencesOfString:@"_" withString:@""] isEqualToString:want]) return d[k];
    return nil;
}

NSString *TFTFormatGameText(NSString *raw, NSDictionary *source) {
    if (!raw.length) return @"";
    NSMutableString *s = [raw mutableCopy];
    NSRegularExpression *curve = [NSRegularExpression regularExpressionWithPattern:@"<TFTCurveTable([^>]*)/?>" options:NSRegularExpressionCaseInsensitive error:nil];
    NSRegularExpression *attr = [NSRegularExpression regularExpressionWithPattern:@"(\\w+)=\"([^\"]*)\"" options:0 error:nil];
    NSArray *matches = [curve matchesInString:s options:0 range:NSMakeRange(0, s.length)];
    for (NSTextCheckingResult *m in matches.reverseObjectEnumerator) {
        NSString *attrs = [s substringWithRange:[m rangeAtIndex:1]];
        NSString *row = @"", *format = @"";
        for (NSTextCheckingResult *a in [attr matchesInString:attrs options:0 range:NSMakeRange(0, attrs.length)]) {
            NSString *k = [attrs substringWithRange:[a rangeAtIndex:1]].lowercaseString, *v = [attrs substringWithRange:[a rangeAtIndex:2]];
            if ([k isEqualToString:@"row"]) row = v; else if ([k isEqualToString:@"format"]) format = v;
        }
        id val = FindKeyCI(source[@"curveValues"], row) ?: FindKeyCI(source[@"curveTable"], row) ?: FindKeyCI(source[@"effects"], row) ?: FindKeyCI(source[@"variables"], row);
        NSString *fl = format.lowercaseString;
        BOOL pct = [fl containsString:@"percent"] || [fl isEqualToString:@"p"];
        if ([fl containsString:@"minusone"] && [val isKindOfClass:[NSArray class]]) {
            NSMutableArray *adj = [NSMutableArray array];
            for (id x0 in val) {
                id x = ([x0 isKindOfClass:[NSArray class]] && [x0 count] == 2) ? x0[1] : x0;
                if ([x isKindOfClass:[NSNumber class]]) [adj addObject:@([x doubleValue] - 1)];
            }
            val = adj;
        }
        NSString *t = NumText(val, pct);
        [s replaceCharactersInRange:m.range withString:t.length ? t : @"?"];
    }
    NSString *out = [s stringByReplacingOccurrencesOfString:@"<br>" withString:@" "];
    out = [[NSRegularExpression regularExpressionWithPattern:@"%i:[A-Za-z0-9_]+%\\s*" options:0 error:nil] stringByReplacingMatchesInString:out options:0 range:NSMakeRange(0, out.length) withTemplate:@""];
    out = [out stringByReplacingOccurrencesOfString:@"<br/>" withString:@" "];
    out = [[NSRegularExpression regularExpressionWithPattern:@"<[^>]+>" options:0 error:nil] stringByReplacingMatchesInString:out options:0 range:NSMakeRange(0, out.length) withTemplate:@""];
    out = [[NSRegularExpression regularExpressionWithPattern:@"%i:[A-Za-z]+%" options:0 error:nil] stringByReplacingMatchesInString:out options:0 range:NSMakeRange(0, out.length) withTemplate:@""];
    out = [[NSRegularExpression regularExpressionWithPattern:@"\\s{2,}" options:0 error:nil] stringByReplacingMatchesInString:out options:0 range:NSMakeRange(0, out.length) withTemplate:@" "];
    return [out stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

// Điều kiện mở khoá tướng: tìm mọi trường có chữ "unlock" trong dữ liệu tướng.
static NSString *UnlockText(NSDictionary *d) {
    if (![d isKindOfClass:[NSDictionary class]]) return @"";
    NSDictionary *u = [d[@"unlock"] isKindOfClass:[NSDictionary class]] ? d[@"unlock"] : nil;
    if (u) {
        NSString *t = Str(u[@"manual_conditions"]);
        if (!t.length) {
            NSMutableArray *parts = [NSMutableArray array];
            for (id c in Arr(u[@"conditions"])) {
                NSString *x = Str(Dict(c)[@"text"]);
                if (!x.length) x = TFTFormatGameText(Str(Dict(c)[@"description"]), Dict(c));
                if (x.length) [parts addObject:x];
            }
            t = [parts componentsJoinedByString:@" · "];
        }
        t = TFTFormatGameText(t, u);
        NSInteger lv = [u[@"levelRequired"] integerValue];
        if (lv > 0 && t.length) t = [NSString stringWithFormat:@"%@ (%@)", t, [NSString stringWithFormat:(TFTIsEnglish() ? @"needs Lv%ld" : @"cần cấp %ld"), (long)lv]];
        if (t.length) return t;
    }
    for (NSString *k in d) {
        if ([k.lowercaseString rangeOfString:@"unlock"].location == NSNotFound) continue;
        id v = d[k];
        NSString *t = @"";
        if ([v isKindOfClass:[NSString class]]) t = v;
        else if ([v isKindOfClass:[NSDictionary class]]) {
            for (NSString *kk in @[@"desc", @"description", @"text", @"name", @"condition", @"tooltip"]) {
                id x = FindKeyCI(v, kk);
                if ([x isKindOfClass:[NSString class]] && [x length]) { t = x; break; }
            }
            if (!t.length) t = TFTFormatGameText(Str(FindKeyCI(v, @"desc")), v);
            else t = TFTFormatGameText(t, v);
        } else if ([v isKindOfClass:[NSArray class]]) {
            NSMutableArray *parts = [NSMutableArray array];
            for (id x in (NSArray *)v) {
                if ([x isKindOfClass:[NSString class]]) [parts addObject:x];
                else if ([x isKindOfClass:[NSDictionary class]]) {
                    NSString *xs = Str(FindKeyCI(x, @"desc")) ?: @"";
                    if (!xs.length) xs = Str(FindKeyCI(x, @"description"));
                    if (xs.length) [parts addObject:TFTFormatGameText(xs, x)];
                }
            }
            t = [parts componentsJoinedByString:@" · "];
        }
        t = TFTFormatGameText(t, d);
        if (t.length > 3 && ![t.lowercaseString isEqualToString:@"true"] && ![t.lowercaseString isEqualToString:@"false"]) return t;
    }
    return @"";
}

// Bản dịch tiếng Việt của mẹo TFT Academy (tiếng Anh): lưu trong máy, dịch một lần bằng AI đang chọn.
static NSMutableDictionary<NSString *, NSString *> *TransMap(void) {
    static NSMutableDictionary *m;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ m = [[NSUserDefaults.standardUserDefaults dictionaryForKey:@"acTransVi"] mutableCopy] ?: [NSMutableDictionary dictionary]; });
    return m;
}

NSString *TFTTranslateText(NSString *en) {
    if (!en.length || TFTIsEnglish()) return en;
    NSString *v = nil;
    @synchronized (TransMap()) { v = TransMap()[en]; }
    return v.length ? v : en;
}

// "Stage 3: Hold …" → "Giai đoạn 3: …" (giữ cấu trúc để đọc số giai đoạn).
NSString *TFTLocalizedTip(NSString *tip) {
    if (!tip.length || TFTIsEnglish()) return tip;
    NSRange c = [tip rangeOfString:@": "];
    if (c.location == NSNotFound) return TFTTranslateText(tip);
    NSString *head = [tip substringToIndex:c.location], *body = [tip substringFromIndex:NSMaxRange(c)];
    head = [[head stringByReplacingOccurrencesOfString:@"Stage" withString:@"Giai đoạn"] stringByReplacingOccurrencesOfString:@"Augments" withString:@"Lõi"];
    return [NSString stringWithFormat:@"%@: %@", head, TFTTranslateText(body)];
}

@interface TFTMetaComp ()
- (tft_roll_style)rollStyle:(int *)target label:(NSString *_Nonnull *_Nonnull)label;
@end

#pragma mark - Item / Unit

@implementation TFTMetaItem
- (NSDictionary *)dictionary {
    NSMutableArray *cp = [NSMutableArray array];
    for (TFTMetaItem *c in _components) [cp addObject:[c dictionary]];
    return @{@"k": _key ?: @"", @"n": _name ?: @"", @"i": _imageURL ?: @"", @"t": _tier ?: @"", @"d": _desc ?: @"", @"cp": cp,
             @"ra": _rarity ?: @""};
}
+ (instancetype)itemFromDictionary:(NSDictionary *)d {
    TFTMetaItem *it = [TFTMetaItem new];
    it.key = Str(d[@"k"]); it.name = Str(d[@"n"]); it.imageURL = Str(d[@"i"]);
    it.tier = Str(d[@"t"]); it.desc = Str(d[@"d"]); it.rarity = Str(d[@"ra"]);
    NSMutableArray *cp = [NSMutableArray array];
    for (id x in Arr(d[@"cp"])) [cp addObject:[TFTMetaItem itemFromDictionary:Dict(x)]];
    it.components = cp;
    return it;
}
@end

@implementation TFTMetaUnit
- (instancetype)init { if ((self = [super init])) { _pos = -1; _role = @""; } return self; }
- (NSDictionary *)dictionary {
    NSMutableArray *items = [NSMutableArray array];
    for (TFTMetaItem *it in _items) [items addObject:[it dictionary]];
    return @{@"k": _key ?: @"", @"n": _name ?: @"", @"i": _imageURL ?: @"", @"c": @(_cost), @"s": @(_star), @"it": items,
             @"p": @(_pos), @"r": _role ?: @"", @"ul": _unlock ?: @""};
}
+ (instancetype)unitFromDictionary:(NSDictionary *)d {
    TFTMetaUnit *u = [TFTMetaUnit new];
    u.key = Str(d[@"k"]); u.name = Str(d[@"n"]); u.imageURL = Str(d[@"i"]);
    u.cost = [d[@"c"] integerValue]; u.star = [d[@"s"] integerValue];
    u.pos = d[@"p"] ? [d[@"p"] integerValue] : -1;
    u.role = Str(d[@"r"]);
    u.unlock = Str(d[@"ul"]);
    NSMutableArray *items = [NSMutableArray array];
    for (id x in Arr(d[@"it"])) [items addObject:[TFTMetaItem itemFromDictionary:Dict(x)]];
    u.items = items;
    return u;
}
@end

#pragma mark - Trait

@implementation TFTMetaTrait
- (NSDictionary *)dictionary { return @{@"k": _key ?: @"", @"n": _name ?: @"", @"s": _style ?: @"", @"c": @(_count), @"i": _imageURL ?: @""}; }
+ (instancetype)traitFromDictionary:(NSDictionary *)d {
    TFTMetaTrait *t = [TFTMetaTrait new];
    t.key = Str(d[@"k"]); t.name = Str(d[@"n"]); t.style = Str(d[@"s"]); t.count = [d[@"c"] integerValue]; t.imageURL = Str(d[@"i"]);
    return t;
}
@end

static NSInteger StyleRank(NSString *s) {
    NSDictionary *m = @{@"chromatic": @5, @"prismatic": @5, @"unique": @4, @"gold": @3, @"silver": @2, @"bronze": @1};
    return [m[s.lowercaseString] integerValue];
}

static NSArray *SortTraits(NSArray<TFTMetaTrait *> *t) {
    return [t sortedArrayUsingComparator:^NSComparisonResult(TFTMetaTrait *a, TFTMetaTrait *b) {
        NSInteger ra = StyleRank(a.style), rb = StyleRank(b.style);
        if (ra != rb) return ra > rb ? NSOrderedAscending : NSOrderedDescending;
        return a.count > b.count ? NSOrderedAscending : (a.count < b.count ? NSOrderedDescending : NSOrderedSame);
    }];
}

#pragma mark - Comp

@implementation TFTMetaComp {
    tft_comp_preset _preset;
    BOOL _presetReady;
    NSMutableArray<NSData *> *_cstrings;
}

- (const char *)keepCString:(NSString *)s {
    if (!_cstrings) _cstrings = [NSMutableArray array];
    NSMutableData *d = [[s ?: @"" dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    [d appendBytes:"\0" length:1];
    [_cstrings addObject:d];
    return (const char *)d.bytes;
}

- (NSString *)carryName {
    TFTMetaUnit *best = nil;
    for (TFTMetaUnit *u in _units) {
        if (u.items.count < 3) continue;
        if (!best || u.cost >= best.cost) best = u;
    }
    if (!best) {
        for (TFTMetaUnit *u in _units) if (!best || u.items.count > best.items.count) best = u;
    }
    return best.name ?: @"";
}

- (NSString *)unitsCSV {
    NSMutableArray *names = [NSMutableArray array];
    for (TFTMetaUnit *u in _units) if (u.name.length) [names addObject:u.name];
    return [names componentsJoinedByString:@", "];
}

- (NSString *)statsLine {
    NSMutableArray *parts = [NSMutableArray array];
    if (_avgPlace > 0) [parts addObject:[NSString stringWithFormat:TFTL(@"Hạng TB %.2f", @"Avg %.2f"), _avgPlace]];
    if (_top4Rate > 0) [parts addObject:[NSString stringWithFormat:@"Top4 %.0f%%", _top4Rate * 100]];
    if (_winRate > 0) [parts addObject:[NSString stringWithFormat:@"Top1 %.1f%%", _winRate * 100]];
    if (_cost > 0) [parts addObject:[NSString stringWithFormat:TFTL(@"%ld vàng", @"%ld gold"), (long)_cost]];
    return [parts componentsJoinedByString:@" · "];
}

// Đoán cách lên cấp/roll để bộ tư vấn kinh tế dùng.
- (tft_roll_style)rollStyle:(int *)target label:(NSString **)label {
    NSString *lv = _levelling.lowercaseString;
    int slowLevel = 0;
    if ([lv containsString:@"reroll"] || [lv hasPrefix:@"lvl"]) {
        NSScanner *sc = [NSScanner scannerWithString:lv];
        [sc scanUpToCharactersFromSet:NSCharacterSet.decimalDigitCharacterSet intoString:nil];
        int n = 0;
        if ([sc scanInt:&n]) slowLevel = n;
    }
    if (slowLevel == 0 && ![lv containsString:@"fast"]) {
        // lolchess: suy ra từ tướng 3★ rẻ nhất.
        NSInteger minCost = 99;
        for (TFTMetaUnit *u in _units) {
            if (u.star >= 3 && u.cost >= 1 && u.cost <= 3 && u.cost < minCost) minCost = u.cost;
        }
        if (minCost <= 3) slowLevel = (int)(minCost + 4);  // 1→L5, 2→L6, 3→L7
        else if ([_name.lowercaseString containsString:@"reroll"]) slowLevel = 6;
    }
    if (slowLevel >= 5 && slowLevel <= 7) {
        *target = slowLevel;
        *label = [NSString stringWithFormat:TFTL(@"Reroll L%d · Slow roll >50v", @"Reroll L%d · Slow roll >50g"), slowLevel];
        return slowLevel == 5 ? TFT_ROLL_STYLE_SLOW_L5 : (slowLevel == 6 ? TFT_ROLL_STYLE_SLOW_L6 : TFT_ROLL_STYLE_SLOW_L7);
    }
    *target = 8;
    *label = [lv containsString:@"9"] ? TFTL(@"Fast 9 · Roll 4-2, lên 9", @"Fast 9 · Roll 4-2, then 9") : @"Fast 8 · Roll 4-2 / 4-5";
    return TFT_ROLL_STYLE_FAST_8;
}

- (const tft_comp_preset *)preset {
    if (_presetReady) return &_preset;
    int target = 8;
    NSString *label = @"";
    tft_roll_style style = [self rollStyle:&target label:&label];
    _preset.id = [self keepCString:_compId];
    _preset.name = [self keepCString:_name];
    _preset.carry = [self keepCString:[self carryName]];
    _preset.units_csv = [self keepCString:[self unitsCSV]];
    _preset.style_label = [self keepCString:label];
    _preset.style = style;
    _preset.target_level = target;
    switch (style) {
        case TFT_ROLL_STYLE_SLOW_L5: _preset.roll_stage_major = 3; _preset.roll_stage_minor = 1; _preset.min_gold_floor = 50; break;
        case TFT_ROLL_STYLE_SLOW_L6: _preset.roll_stage_major = 3; _preset.roll_stage_minor = 2; _preset.min_gold_floor = 50; break;
        case TFT_ROLL_STYLE_SLOW_L7: _preset.roll_stage_major = 4; _preset.roll_stage_minor = 1; _preset.min_gold_floor = 50; break;
        default: _preset.roll_stage_major = 4; _preset.roll_stage_minor = 2; _preset.min_gold_floor = 30; break;
    }
    _presetReady = YES;
    return &_preset;
}

- (NSArray *)traitDicts {
    NSMutableArray *a = [NSMutableArray array];
    for (TFTMetaTrait *t in _traits) [a addObject:[t dictionary]];
    return a;
}

- (NSDictionary *)dictionary {
    NSMutableArray *units = [NSMutableArray array];
    for (TFTMetaUnit *u in _units) [units addObject:[u dictionary]];
    return @{@"id": _compId ?: @"", @"src": _source ?: @"", @"n": _name ?: @"", @"t": _tier ?: @"",
             @"lv": _levelling ?: @"", @"tag": _tag ?: @"", @"avg": @(_avgPlace), @"t4": @(_top4Rate),
             @"w": @(_winRate), @"p": @(_pickRate), @"g": @(_games), @"c": @(_cost),
             @"u": units, @"a": _augments ?: @[], @"ak": _augmentKeys ?: @[], @"tr": [self traitDicts], @"lb": [self levelBoardDicts],
             @"tp": _tips ?: @[], @"eu": [self unitDicts:_earlyUnits], @"cr": [self itemDicts:_carousel], @"df": _difficulty ?: @""};
}

- (NSArray *)unitDicts:(NSArray<TFTMetaUnit *> *)a { NSMutableArray *o = [NSMutableArray array]; for (TFTMetaUnit *u in a) [o addObject:[u dictionary]]; return o; }
- (NSArray *)itemDicts:(NSArray<TFTMetaItem *> *)a { NSMutableArray *o = [NSMutableArray array]; for (TFTMetaItem *i in a) [o addObject:[i dictionary]]; return o; }

- (NSString *)tipForRound:(NSString *)round {
    NSArray *rp = [round componentsSeparatedByString:@"-"];
    if (rp.count != 2 || !_tips.count) return nil;
    NSInteger st = [rp[0] integerValue];
    NSString *best = nil; NSInteger bestStage = -1;
    for (NSString *t in _tips) {
        NSScanner *sc = [NSScanner scannerWithString:t];
        [sc scanUpToCharactersFromSet:NSCharacterSet.decimalDigitCharacterSet intoString:nil];
        NSInteger n = 0;
        if (![sc scanInteger:&n]) continue;
        if (n <= st && n > bestStage) { bestStage = n; best = t; }   // mẹo của giai đoạn gần nhất đã tới
    }
    return best;
}

- (NSDictionary *)levelBoardDicts {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSNumber *L in _levelBoards) {
        NSMutableArray *arr = [NSMutableArray array];
        for (TFTMetaUnit *u in _levelBoards[L]) [arr addObject:[u dictionary]];
        out[L.stringValue] = arr;
    }
    return out;
}

+ (instancetype)compFromDictionary:(NSDictionary *)d {
    if (![d isKindOfClass:[NSDictionary class]] || !Str(d[@"id"]).length) return nil;
    TFTMetaComp *c = [TFTMetaComp new];
    c.compId = Str(d[@"id"]); c.source = Str(d[@"src"]); c.name = Str(d[@"n"]); c.tier = Str(d[@"t"]);
    c.levelling = Str(d[@"lv"]); c.tag = Str(d[@"tag"]);
    c.avgPlace = [d[@"avg"] doubleValue]; c.top4Rate = [d[@"t4"] doubleValue]; c.winRate = [d[@"w"] doubleValue];
    c.pickRate = [d[@"p"] doubleValue]; c.games = [d[@"g"] integerValue]; c.cost = [d[@"c"] integerValue];
    NSMutableArray *units = [NSMutableArray array];
    for (id x in Arr(d[@"u"])) [units addObject:[TFTMetaUnit unitFromDictionary:Dict(x)]];
    c.units = units;
    NSMutableDictionary *lb = [NSMutableDictionary dictionary];
    NSDictionary *lbd = Dict(d[@"lb"]);
    for (NSString *k in lbd) {
        NSMutableArray *arr = [NSMutableArray array];
        for (id x in Arr(lbd[k])) [arr addObject:[TFTMetaUnit unitFromDictionary:Dict(x)]];
        if (arr.count) lb[@(k.integerValue)] = arr;
    }
    c.levelBoards = lb.count ? lb : nil;
    NSMutableArray *aug = [NSMutableArray array];
    for (id x in Arr(d[@"a"])) if (Str(x).length) [aug addObject:Str(x)];
    c.augments = aug;
    NSMutableArray *ak = [NSMutableArray array];
    for (id x in Arr(d[@"ak"])) if (Str(x).length) [ak addObject:Str(x)];
    c.augmentKeys = ak;
    NSMutableArray *tr = [NSMutableArray array];
    for (id x in Arr(d[@"tr"])) [tr addObject:[TFTMetaTrait traitFromDictionary:Dict(x)]];
    c.traits = tr;
    NSMutableArray *tp = [NSMutableArray array];
    for (id x in Arr(d[@"tp"])) if (Str(x).length) [tp addObject:Str(x)];
    c.tips = tp.count ? tp : nil;
    NSMutableArray *eu = [NSMutableArray array];
    for (id x in Arr(d[@"eu"])) [eu addObject:[TFTMetaUnit unitFromDictionary:Dict(x)]];
    c.earlyUnits = eu.count ? eu : nil;
    NSMutableArray *cr = [NSMutableArray array];
    for (id x in Arr(d[@"cr"])) [cr addObject:[TFTMetaItem itemFromDictionary:Dict(x)]];
    c.carousel = cr.count ? cr : nil;
    c.difficulty = Str(d[@"df"]).length ? Str(d[@"df"]) : nil;
    return c;
}
@end

#pragma mark - Store

#pragma mark - Guide

@implementation TFTCompGuide
- (NSArray<TFTMetaUnit *> *)boardForLevel:(NSInteger)level {
    NSArray *b = _boards[@(level)];
    if (b.count) return b;
    // gần nhất phía dưới, rồi phía trên
    for (NSInteger l = level - 1; l >= 3; l--) if (_boards[@(l)].count) return _boards[@(l)];
    for (NSInteger l = level + 1; l <= 11; l++) if (_boards[@(l)].count) return _boards[@(l)];
    return @[];
}
- (NSDictionary *)dictionary {
    NSMutableDictionary *b = [NSMutableDictionary dictionary], *t = [NSMutableDictionary dictionary];
    [_boards enumerateKeysAndObjectsUsingBlock:^(NSNumber *k, NSArray *units, BOOL *stop) {
        NSMutableArray *a = [NSMutableArray array];
        for (TFTMetaUnit *u in units) [a addObject:[u dictionary]];
        b[k.stringValue] = a;
    }];
    [_timing enumerateKeysAndObjectsUsingBlock:^(NSNumber *k, NSString *v, BOOL *stop) { t[k.stringValue] = v; }];
    NSMutableArray *aug = [NSMutableArray array];
    for (TFTMetaItem *a in _augments) [aug addObject:[a dictionary]];
    NSMutableArray *gen = [NSMutableArray array];
    for (TFTMetaItem *a in _generalAugments) [gen addObject:[a dictionary]];
    return @{@"id": _compId ?: @"", @"note": _note ?: @"", @"b": b, @"t": t, @"r": @(_rollLevel), @"a": aug, @"ga": gen,
             @"f": @(_fetched.timeIntervalSince1970)};
}
+ (instancetype)guideFromDictionary:(NSDictionary *)d {
    if (!Str(d[@"id"]).length) return nil;
    TFTCompGuide *g = [TFTCompGuide new];
    g.compId = Str(d[@"id"]); g.note = Str(d[@"note"]); g.rollLevel = [d[@"r"] integerValue];
    NSMutableDictionary *b = [NSMutableDictionary dictionary], *t = [NSMutableDictionary dictionary];
    [Dict(d[@"b"]) enumerateKeysAndObjectsUsingBlock:^(NSString *k, id v, BOOL *stop) {
        NSMutableArray *a = [NSMutableArray array];
        for (id x in Arr(v)) [a addObject:[TFTMetaUnit unitFromDictionary:Dict(x)]];
        b[@(k.integerValue)] = a;
    }];
    [Dict(d[@"t"]) enumerateKeysAndObjectsUsingBlock:^(NSString *k, id v, BOOL *stop) { t[@(k.integerValue)] = Str(v); }];
    g.boards = b; g.timing = t;
    NSMutableArray *aug = [NSMutableArray array];
    for (id x in Arr(d[@"a"])) [aug addObject:[TFTMetaItem itemFromDictionary:Dict(x)]];
    g.augments = aug;
    NSMutableArray *gen = [NSMutableArray array];
    for (id x in Arr(d[@"ga"])) [gen addObject:[TFTMetaItem itemFromDictionary:Dict(x)]];
    g.generalAugments = gen;
    g.fetched = [NSDate dateWithTimeIntervalSince1970:[d[@"f"] doubleValue]];
    return g;
}
@end

@implementation TFTMetaStore {
    NSString *_metatftSet;
    NSDictionary *_lookup;
    NSDictionary *_augTiers;
    NSArray *_augGlobal;   // [{label, content:[{id}]}] từ augments_tiers
    NSArray *_lcChamps, *_lcItems;   // danh sách tướng / trang bị từ lolchess.gg (bổ sung cho MetaTFT)
    NSDate *_augTiersFetched;
    NSMutableDictionary<NSString *, TFTCompGuide *> *_guides;
    NSArray<TFTMetaComp *> *_lolchess;
    NSArray<TFTMetaComp *> *_metatft;
    NSArray<TFTMetaComp *> *_academy;
    NSString *_academyPatch;
    NSDictionary<NSString *, NSString *> *_acAugTier, *_acItemTier;   // TFT Academy: apiName → bậc
    NSDictionary<NSString *, NSString *> *_rarityByAPI;
    BOOL _translating;   // da_xxx (chữ thường) → Silver/Gold/Prismatic
    NSString *_lolchessPatch;
    NSString *_metatftPatch;
    NSURLSession *_session;
    NSMutableArray *_waiters;
    NSMutableDictionary<NSString *, NSNumber *> *_referenceTimes;
    NSSet<NSString *> *_failedReferences;
}

+ (TFTMetaStore *)shared {
    static TFTMetaStore *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [TFTMetaStore new]; });
    return s;
}

- (instancetype)init {
    if ((self = [super init])) {
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
        cfg.timeoutIntervalForRequest = 30;
        cfg.timeoutIntervalForResource = 90;
        cfg.HTTPAdditionalHeaders = @{@"User-Agent": kUA};
        _session = [NSURLSession sessionWithConfiguration:cfg];
        _waiters = [NSMutableArray array];
        _guides = [NSMutableDictionary dictionary];
        _metatftSet = @"TFTSet19";
        _lolchess = @[];
        _metatft = @[];
        _academy = @[];
        _patchLabel = @"";
        _lastError = @"";
        [self loadCache];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(languageChanged) name:TFTLanguageChangedNotification object:nil];
    }
    return self;
}

- (void)languageChanged {
    _lolchess = @[]; _metatft = @[]; _academy = @[]; _lookup = nil; _lastUpdated = nil;
    @synchronized (self) { _rarityByAPI = nil; }
    [_guides removeAllObjects];
    [self loadCache];
    [NSNotificationCenter.defaultCenter postNotificationName:TFTMetaStoreDidUpdateNotification object:self];
    [self refreshIfStale];
}

- (NSArray<TFTMetaComp *> *)comps {
    return [[_academy ?: @[] arrayByAddingObjectsFromArray:_lolchess] arrayByAddingObjectsFromArray:_metatft];
}

- (TFTMetaComp *)compWithId:(NSString *)compId {
    for (TFTMetaComp *c in self.comps) if ([c.compId isEqualToString:compId]) return c;
    for (TFTMetaComp *c in self.customComps) if ([c.compId isEqualToString:compId]) return c;
    return nil;
}

- (NSArray<TFTMetaComp *> *)customComps {
    NSMutableArray *out = [NSMutableArray array];
    for (id d in Arr([NSUserDefaults.standardUserDefaults arrayForKey:@"customComps"])) {
        TFTMetaComp *c = [TFTMetaComp compFromDictionary:Dict(d)];
        if (c) [out addObject:c];
    }
    return out;
}

- (void)saveCustomComp:(TFTMetaComp *)comp {
    NSMutableArray *arr = [Arr([NSUserDefaults.standardUserDefaults arrayForKey:@"customComps"]) mutableCopy];
    NSUInteger idx = NSNotFound;
    for (NSUInteger i = 0; i < arr.count; i++) if ([Str(Dict(arr[i])[@"id"]) isEqualToString:comp.compId] || [Str(Dict(arr[i])[@"compId"]) isEqualToString:comp.compId]) idx = i;
    NSDictionary *d = [comp dictionary];
    if (idx == NSNotFound) [arr insertObject:d atIndex:0]; else arr[idx] = d;
    [NSUserDefaults.standardUserDefaults setObject:arr forKey:@"customComps"];
}

- (void)deleteCustomComp:(NSString *)compId {
    NSMutableArray *arr = [Arr([NSUserDefaults.standardUserDefaults arrayForKey:@"customComps"]) mutableCopy];
    NSIndexSet *rm = [arr indexesOfObjectsPassingTest:^BOOL(id d, NSUInteger i, BOOL *stop) {
        return [Str(Dict(d)[@"id"]) isEqualToString:compId] || [Str(Dict(d)[@"compId"]) isEqualToString:compId];
    }];
    [arr removeObjectsAtIndexes:rm];
    [NSUserDefaults.standardUserDefaults setObject:arr forKey:@"customComps"];
}

- (NSDictionary<NSString *, NSArray<TFTMetaItem *> *> *)itemCatalog {
    NSMutableDictionary *ref = [NSMutableDictionary dictionary];
    for (id x in Arr(_lookup[@"items"])) ref[Str(Dict(x)[@"apiName"])] = x;
    NSMutableArray *normal = [NSMutableArray array], *radiant = [NSMutableArray array], *artifact = [NSMutableArray array], *emblem = [NSMutableArray array], *component = [NSMutableArray array];
    for (id x in Arr(_lookup[@"items"])) {
        NSDictionary *d = Dict(x);
        NSString *api = Str(d[@"apiName"]), *name = Str(d[@"name"]);
        if (!api.length || name.length < 2) continue;
        NSString *low = api.lowercaseString;
        if ([low containsString:@"tutorial"] || [low containsString:@"debug"] || [low containsString:@"consumable"] || [low containsString:@"augment"]) continue;
        NSArray *comp = Arr(d[@"composition"]);
        TFTMetaItem *it = [TFTMetaItem new];
        it.key = api;
        it.name = name;
        it.imageURL = [NSString stringWithFormat:@"https://cdn.metatft.com/file/metatft/items/%@.png", low];
        it.desc = TFTFormatGameText(Str(d[@"desc"]), d);
        it.tier = _acItemTier[api] ?: @"";
        NSMutableArray *parts = [NSMutableArray array];
        for (id ck in comp) {
            NSDictionary *cd = Dict(ref[Str(ck)]);
            TFTMetaItem *c = [TFTMetaItem new];
            c.key = Str(ck); c.name = Str(cd[@"name"]);
            c.imageURL = [NSString stringWithFormat:@"https://cdn.metatft.com/file/metatft/items/%@.png", c.key.lowercaseString];
            [parts addObject:c];
        }
        it.components = parts;
        if ([low containsString:@"component"] && comp.count == 0) [component addObject:it];
        else if ([low containsString:@"radiant"]) [radiant addObject:it];
        else if ([low containsString:@"artifact"] || [low containsString:@"ornn"]) [artifact addObject:it];
        else if ([low containsString:@"emblem"]) [emblem addObject:it];
        else if (comp.count == 2) [normal addObject:it];
    }
    // Bổ sung từ lolchess.gg (đã chia nhóm sẵn): món nào MetaTFT chưa có thì thêm vào.
    [self loadLolchessRefsIfNeeded];
    NSMutableSet *have = [NSMutableSet set];
    for (NSArray *arr in @[normal, radiant, artifact, emblem]) for (TFTMetaItem *it in arr) [have addObject:it.name.lowercaseString];
    for (id x in _lcItems) {
        NSDictionary *d = Dict(x);
        NSString *name = Str(d[@"name"]);
        if (name.length < 2 || [d[@"isHidden"] boolValue] || [have containsObject:name.lowercaseString]) continue;
        NSMutableArray *dest = [d[@"isRadiant"] boolValue] ? radiant : [d[@"isArtifact"] boolValue] ? artifact :
                               [d[@"isEmblem"] boolValue] ? emblem : [d[@"isNormal"] boolValue] ? normal : nil;
        if (!dest) continue;
        TFTMetaItem *it = [TFTMetaItem new];
        it.key = Str(d[@"key"]);
        it.name = name;
        it.imageURL = Str(d[@"imageUrl"]);
        it.desc = TFTFormatGameText(Str(d[@"desc"]), @{});
        it.components = @[];
        [dest addObject:it];
        [have addObject:name.lowercaseString];
    }
    NSComparator byName = ^NSComparisonResult(TFTMetaItem *a, TFTMetaItem *b) { return [a.name localizedCompare:b.name]; };
    return @{@"normal": [normal sortedArrayUsingComparator:byName], @"radiant": [radiant sortedArrayUsingComparator:byName],
             @"artifact": [artifact sortedArrayUsingComparator:byName], @"emblem": [emblem sortedArrayUsingComparator:byName],
             @"component": [component sortedArrayUsingComparator:byName]};
}

- (TFTReferenceAge)referenceAgeForSource:(NSString *)source {
    return TFTReferenceAgeAt([_referenceTimes[source] doubleValue], NSDate.date.timeIntervalSince1970, kStaleAfter);
}

- (NSDate *)referenceDateForSource:(NSString *)source {
    if ([self referenceAgeForSource:source] == TFTReferenceUnknown) return nil;
    return [NSDate dateWithTimeIntervalSince1970:[_referenceTimes[source] doubleValue]];
}

- (BOOL)referenceRefreshFailedForSource:(NSString *)source {
    return [_failedReferences containsObject:source];
}

- (NSString *)referencePatchForSource:(NSString *)source {
    if ([source isEqualToString:@"TFT Academy"]) return _academyPatch ?: @"";
    if ([source isEqualToString:@"lolchess"]) return _lolchessPatch ?: @"";
    if ([source isEqualToString:@"MetaTFT"]) return _metatftPatch ?: @"";
    return @"";
}

- (NSString *)updatedAgoText {
    if (!_lastUpdated) return TFTL(@"chưa cập nhật", @"not updated yet");
    NSTimeInterval s = -[_lastUpdated timeIntervalSinceNow];
    if (s < 90) return TFTL(@"vừa cập nhật", @"just updated");
    if (s < 3600) return [NSString stringWithFormat:TFTL(@"%.0f phút trước", @"%.0f min ago"), s / 60];
    if (s < 86400) return [NSString stringWithFormat:TFTL(@"%.0f giờ trước", @"%.0f h ago"), s / 3600];
    return [NSString stringWithFormat:TFTL(@"%.0f ngày trước", @"%.0f days ago"), s / 86400];
}

#pragma mark Cache

- (NSURL *)cacheURL {
    NSURL *docs = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    return [docs URLByAppendingPathComponent:[NSString stringWithFormat:@"meta_cache_%@.json", TFTLangCode()]];
}

- (NSURL *)lookupURLForSet:(NSString *)set {
    NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    return [caches URLByAppendingPathComponent:[NSString stringWithFormat:@"metatft_lookup_%@_%@.json", set, TFTLangCode()]];
}

- (NSArray *)compsFromArray:(id)arr {
    NSMutableArray *out = [NSMutableArray array];
    for (id d in Arr(arr)) { TFTMetaComp *c = [TFTMetaComp compFromDictionary:d]; if (c) [out addObject:c]; }
    return out;
}

- (void)loadCache {
    NSData *data = [NSData dataWithContentsOfURL:[self cacheURL]];
    NSDictionary *root = data ? Dict([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]) : @{};
    if (!root.count) {
        NSString *bundled = [NSBundle.mainBundle pathForResource:@"meta_seed" ofType:@"json"];
        if (bundled) root = Dict([NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:bundled] options:0 error:nil]);
    }
    _lolchess = [self compsFromArray:root[@"lolchess"]];
    _metatft = [self compsFromArray:root[@"metatft"]];
    _academy = [root[@"acv"] integerValue] == 2 && [Str(root[@"acl"]) isEqualToString:TFTLangCode()] ? [self compsFromArray:root[@"academy"]] : @[];
    _academyPatch = Str(root[@"ap"]);
    _acAugTier = Dict(root[@"aat"]);
    _acItemTier = Dict(root[@"ait"]);
    _lolchessPatch = Str(root[@"lp"]);
    _metatftPatch = Str(root[@"mp"]);
    if (Str(root[@"ms"]).length) _metatftSet = Str(root[@"ms"]);
    for (id g in Arr(root[@"guides3"])) {
        TFTCompGuide *guide = [TFTCompGuide guideFromDictionary:Dict(g)];
        if (guide) _guides[guide.compId] = guide;
    }
    // The old global "updated" field is the newest successful refresh, not
    // proof that all three providers succeeded. Do not inherit it per source.
    _referenceTimes = [NSMutableDictionary dictionary];
    _failedReferences = [NSSet set];
    NSDictionary *times = Dict(root[@"sourceUpdated"]);
    for (NSString *source in @[@"TFT Academy", @"lolchess", @"MetaTFT"]) {
        NSNumber *stamp = times[source];
        if ([stamp isKindOfClass:NSNumber.class] &&
            TFTReferenceAgeAt(stamp.doubleValue, NSDate.date.timeIntervalSince1970, kStaleAfter) != TFTReferenceUnknown)
            _referenceTimes[source] = stamp;
    }
    double ts = [root[@"updated"] doubleValue];
    _lastUpdated = ts > 0 ? [NSDate dateWithTimeIntervalSince1970:ts] : nil;
    [self rebuildPatchLabel];
}

- (void)saveCache {
    NSMutableArray *l = [NSMutableArray array], *m = [NSMutableArray array];
    for (TFTMetaComp *c in _lolchess) [l addObject:[c dictionary]];
    for (TFTMetaComp *c in _metatft) [m addObject:[c dictionary]];
    NSMutableArray *ac = [NSMutableArray array];
    for (TFTMetaComp *c in _academy) [ac addObject:[c dictionary]];
    NSMutableArray *guides = [NSMutableArray array];
    for (TFTCompGuide *g in _guides.allValues) [guides addObject:[g dictionary]];
    NSDictionary *root = @{@"updated": @(_lastUpdated.timeIntervalSince1970), @"lp": _lolchessPatch ?: @"",
                           @"mp": _metatftPatch ?: @"", @"ms": _metatftSet ?: @"", @"lolchess": l, @"metatft": m,
                           @"academy": ac, @"acv": @2, @"acl": TFTLangCode(), @"ap": _academyPatch ?: @"", @"aat": _acAugTier ?: @{}, @"ait": _acItemTier ?: @{},
                           @"guides3": guides, @"sourceUpdated": [_referenceTimes copy] ?: @{}};
    NSData *data = [NSJSONSerialization dataWithJSONObject:root options:0 error:nil];
    [data writeToURL:[self cacheURL] atomically:YES];
}

- (void)rebuildPatchLabel {
    NSMutableArray *p = [NSMutableArray array];
    if (_academy.count) [p addObject:_academyPatch.length ? [@"TFT Academy " stringByAppendingString:_academyPatch] : @"TFT Academy"];
    if (_lolchessPatch.length) [p addObject:[NSString stringWithFormat:@"lolchess %@", _lolchessPatch]];
    if (_metatftPatch.length) [p addObject:[NSString stringWithFormat:@"MetaTFT %@", _metatftPatch]];
    _patchLabel = [p componentsJoinedByString:@" · "];
}

#pragma mark Networking

- (void)get:(NSString *)url referer:(NSString *)referer done:(void (^)(NSData *data, NSString *err))done {
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    if (referer) {
        [req setValue:referer forHTTPHeaderField:@"Referer"];
        NSURL *ru = [NSURL URLWithString:referer];
        [req setValue:[NSString stringWithFormat:@"%@://%@", ru.scheme, ru.host] forHTTPHeaderField:@"Origin"];
    }
    [[_session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *error) {
        NSInteger code = [resp isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)resp).statusCode : 0;
        if (error) { done(nil, error.localizedDescription); return; }
        if (code != 200 || data.length == 0) { done(nil, [NSString stringWithFormat:@"HTTP %ld", (long)code]); return; }
        done(data, nil);
    }] resume];
}

- (void)getJSON:(NSString *)url referer:(NSString *)referer done:(void (^)(id json, NSString *err))done {
    [self get:url referer:referer done:^(NSData *data, NSString *err) {
        if (!data) { done(nil, err); return; }
        id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        done(json, json ? nil : @"JSON lỗi");
    }];
}

- (void)refreshIfStale {
    if (!_lastUpdated || -[_lastUpdated timeIntervalSinceNow] > kStaleAfter || self.comps.count == 0 || _academy.count == 0) {
        [self refreshWithCompletion:nil];
    }
}

- (void)refreshWithCompletion:(void (^)(BOOL, NSString *))completion {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (completion) [self->_waiters addObject:[completion copy]];
        if (self->_isRefreshing) return;
        self->_isRefreshing = YES;
        NSString *referenceLanguage = TFTLangCode();
        [NSNotificationCenter.defaultCenter postNotificationName:TFTMetaStoreDidUpdateNotification object:self];

        dispatch_group_t g = dispatch_group_create();
        __block NSArray *lol = nil, *mt = nil;
        __block NSString *lolPatch = nil, *mtPatch = nil, *lolErr = nil, *mtErr = nil;

        dispatch_group_enter(g);
        [self fetchLolchess:^(NSArray *comps, NSString *patch, NSString *err) {
            lol = comps; lolPatch = patch; lolErr = err;
            dispatch_group_leave(g);
        }];
        dispatch_group_enter(g);
        [self fetchMetaTFT:^(NSArray *comps, NSString *patch, NSString *err) {
            mt = comps; mtPatch = patch; mtErr = err;
            dispatch_group_leave(g);
        }];

        __block NSArray *ac = nil; __block NSString *acErr = nil;
        dispatch_group_enter(g);
        [self fetchAcademy:^(NSArray *comps, NSString *err) {
            ac = comps; acErr = err;
            dispatch_group_leave(g);
        }];

        dispatch_group_notify(g, dispatch_get_main_queue(), ^{
            BOOL any = NO;
            if (ac.count) { self->_academy = ac; any = YES; }
            if (lol.count) { self->_lolchess = lol; self->_lolchessPatch = lolPatch ?: @""; any = YES; }
            if (self->_lookup.count) [self fillUnlocksForComps:self->_lolchess];
            if (mt.count) { self->_metatft = mt; self->_metatftPatch = mtPatch ?: @""; any = YES; }
            NSMutableArray *errs = [NSMutableArray array];
            if (lolErr) [errs addObject:[NSString stringWithFormat:@"lolchess: %@", lolErr]];
            if (mtErr) [errs addObject:[NSString stringWithFormat:@"MetaTFT: %@", mtErr]];
            if (acErr) [errs addObject:[NSString stringWithFormat:@"TFT Academy: %@", acErr]];
            self->_lastError = [errs componentsJoinedByString:@" · "];
            // This metadata does not alter refresh timing, ranking or selection.
            NSNumber *now = @(NSDate.date.timeIntervalSince1970);
            NSMutableSet *failed = [NSMutableSet set];
            if (ac.count) self->_referenceTimes[@"TFT Academy"] = now; else [failed addObject:@"TFT Academy"];
            if (lol.count) self->_referenceTimes[@"lolchess"] = now; else [failed addObject:@"lolchess"];
            if (mt.count) self->_referenceTimes[@"MetaTFT"] = now; else [failed addObject:@"MetaTFT"];
            self->_failedReferences = [failed copy];
            if (![referenceLanguage isEqualToString:TFTLangCode()]) {
                // Never certify the current language with another locale's response.
                [self->_referenceTimes removeAllObjects];
                self->_failedReferences = [NSSet set];
            }
            if (any) {
                self->_lastUpdated = [NSDate date];
                [self rebuildPatchLabel];
                [self saveCache];
            }
            self->_isRefreshing = NO;
            NSString *msg = any
                ? [NSString stringWithFormat:TFTL(@"Đã cập nhật meta: %lu đội TFT Academy + %lu lolchess + %lu MetaTFT%@", @"Meta updated: %lu TFT Academy + %lu lolchess + %lu MetaTFT comps%@"),
                   (unsigned long)self->_academy.count, (unsigned long)self->_lolchess.count, (unsigned long)self->_metatft.count,
                   errs.count ? [NSString stringWithFormat:@" (%@)", self->_lastError] : @""]
                : [NSString stringWithFormat:TFTL(@"Không cập nhật được meta (%@). Đang dùng dữ liệu cũ.", @"Could not update meta (%@). Using saved data."), self->_lastError];
            [self translateTipsIfNeeded];
            NSArray *waiters = [self->_waiters copy];
            [self->_waiters removeAllObjects];
            for (void (^w)(BOOL, NSString *) in waiters) w(any, msg);
            [NSNotificationCenter.defaultCenter postNotificationName:TFTMetaStoreDidUpdateNotification object:self];
        });
    });
}

#pragma mark tftacademy.com

static NSArray<NSString *> *UntranslatedBodies(NSArray<TFTMetaComp *> *comps) {
    NSMutableOrderedSet *todo = [NSMutableOrderedSet orderedSet];
    for (TFTMetaComp *c in comps) for (NSString *t in c.tips) {
        NSRange r = [t rangeOfString:@": "];
        NSString *body = r.location != NSNotFound ? [t substringFromIndex:NSMaxRange(r)] : t;
        BOOL have; @synchronized (TransMap()) { have = TransMap()[body] != nil; }
        if (!have && body.length) [todo addObject:body];
    }
    return todo.array;
}

static void SaveTrans(NSString *en, NSString *vi) {
    if (!en.length || !vi.length) return;
    @synchronized (TransMap()) {
        TransMap()[en] = vi;
        [NSUserDefaults.standardUserDefaults setObject:[TransMap() copy] forKey:@"acTransVi"];
    }
}

// Dịch máy miễn phí (MyMemory) từng câu — dùng khi không có AI trên mạng hoặc AI lỗi.
- (void)machineTranslate:(NSArray<NSString *> *)list index:(NSUInteger)i done:(void (^)(void))done {
    if (i >= list.count) { done(); return; }
    NSString *q = list[i];
    if (q.length > 480) q = [q substringToIndex:480];
    NSURLComponents *uc = [NSURLComponents componentsWithString:@"https://api.mymemory.translated.net/get"];
    uc.queryItems = @[[NSURLQueryItem queryItemWithName:@"q" value:q], [NSURLQueryItem queryItemWithName:@"langpair" value:@"en|vi"]];
    [[_session dataTaskWithURL:uc.URL completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        id j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        NSString *vi = Str(Dict(Dict(j)[@"responseData"])[@"translatedText"]);
        BOOL ok = vi.length && ![vi.uppercaseString containsString:@"MYMEMORY WARNING"] && ![vi.uppercaseString containsString:@"QUERY LENGTH"];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (ok) SaveTrans(list[i], vi);
            if (!ok && !d) { done(); return; }   // mất mạng: dừng
            [self machineTranslate:list index:i + 1 done:done];
        });
    }] resume];
}

- (void)translateTipsOfComp:(TFTMetaComp *)comp {
    if (TFTIsEnglish() || !comp.tips.count) return;
    NSArray *todo = UntranslatedBodies(@[comp]);
    if (!todo.count) return;
    void (^finish)(void) = ^{ [NSNotificationCenter.defaultCenter postNotificationName:TFTMetaStoreDidUpdateNotification object:self]; };
    if (![TFTCloudAI active]) { [self machineTranslate:todo index:0 done:finish]; return; }
    [self aiTranslate:todo done:^(BOOL ok) {
        if (ok) finish();
        else [self machineTranslate:UntranslatedBodies(@[comp]) index:0 done:finish];
    }];
}

- (void)aiTranslate:(NSArray<NSString *> *)chunk done:(void (^)(BOOL ok))done {
    NSData *js = [NSJSONSerialization dataWithJSONObject:chunk options:0 error:nil];
    NSString *sys = @"Bạn là người dịch cho game Đấu Trường Chân Lý (TFT) bản tiếng Việt. Dịch tự nhiên, ngắn gọn như người chơi Việt nói. Giữ nguyên tên tướng. Tên tộc/hệ, trang bị, lõi dùng đúng tên tiếng Việt trong game nếu biết. Các từ reroll, roll, level, slam, AD, AP có thể giữ nguyên. Chỉ trả về một mảng JSON các chuỗi đã dịch, đúng thứ tự và đúng số lượng, không thêm chữ nào khác.";
    NSString *prompt = [@"Dịch mảng sau:\n" stringByAppendingString:[[NSString alloc] initWithData:js encoding:NSUTF8StringEncoding]];
    [TFTCloudAI generateLongSystem:sys prompt:prompt maxTokens:3000 completion:^(NSString *text, NSString *err) {
        NSRange a = [text rangeOfString:@"["], b = [text rangeOfString:@"]" options:NSBackwardsSearch];
        NSArray *out = nil;
        if (a.location != NSNotFound && b.location != NSNotFound && b.location > a.location)
            out = [NSJSONSerialization JSONObjectWithData:[[text substringWithRange:NSMakeRange(a.location, b.location - a.location + 1)] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        BOOL ok = [out isKindOfClass:NSArray.class] && out.count == chunk.count;
        if (ok) for (NSUInteger i = 0; i < chunk.count; i++) if ([out[i] isKindOfClass:NSString.class]) SaveTrans(chunk[i], out[i]);
        done(ok);
    }];
}

// Dịch mẹo Academy sang tiếng Việt bằng AI đang chọn (chỉ khi dùng AI trên mạng). Mỗi câu dịch một lần rồi lưu.
- (void)translateTipsIfNeeded {
    if (TFTIsEnglish() || ![TFTCloudAI active] || _translating) return;
    NSMutableOrderedSet *todo = [NSMutableOrderedSet orderedSet];
    for (TFTMetaComp *c in _academy) for (NSString *t in c.tips) {
        NSRange r = [t rangeOfString:@": "];
        NSString *body = r.location != NSNotFound ? [t substringFromIndex:NSMaxRange(r)] : t;
        BOOL have; @synchronized (TransMap()) { have = TransMap()[body] != nil; }
        if (!have && body.length) [todo addObject:body];
    }
    if (!todo.count) return;
    _translating = YES;
    [self translateBatch:todo.array from:0];
}

- (void)translateBatch:(NSArray<NSString *> *)all from:(NSUInteger)start {
    if (start >= all.count) { _translating = NO; [NSNotificationCenter.defaultCenter postNotificationName:TFTMetaStoreDidUpdateNotification object:self]; return; }
    NSArray *chunk = [all subarrayWithRange:NSMakeRange(start, MIN(12, all.count - start))];
    [self aiTranslate:chunk done:^(BOOL ok) {
        if (ok) { [NSNotificationCenter.defaultCenter postNotificationName:TFTMetaStoreDidUpdateNotification object:self]; [self translateBatch:all from:start + chunk.count]; }
        else { self->_translating = NO; }
    }];
}

- (NSString *)setNumber {
    NSString *digits = [[_metatftSet ?: @"TFTSet19" componentsSeparatedByCharactersInSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet] componentsJoinedByString:@""];
    return digits.length ? digits : @"19";
}

static NSDictionary *TierMap(id tierDict) {
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    NSDictionary *t = Dict(tierDict);
    for (NSString *label in t) for (id api in Arr(t[label])) if (Str(api).length && !m[Str(api)]) m[Str(api)] = label;
    return m;
}

- (void)fetchAcademy:(void (^)(NSArray *, NSString *))done {
    NSString *set = [self setNumber];
    NSString *ref = @"https://tftacademy.com/tierlist/comps";
    // Bậc lõi và trang bị (dùng khi chọn lõi / chọn đồ).
    [self getJSON:[NSString stringWithFormat:@"https://tftacademy.com/api/tierlist/augments?set=%@", set] referer:ref done:^(id json, NSString *e) {
        NSMutableDictionary *m = [NSMutableDictionary dictionary];
        for (id x in Arr(Dict(json)[@"augments_tierlists"])) {
            NSString *stage = Str(Dict(x)[@"stage"]);
            if (stage.length && ![stage isEqualToString:@"All"]) continue;
            [m addEntriesFromDictionary:TierMap(Dict(x)[@"tier"])];
        }
        if (m.count) self->_acAugTier = m;
    }];
    [self getJSON:[NSString stringWithFormat:@"https://tftacademy.com/api/tierlist/items?set=%@", set] referer:ref done:^(id json, NSString *e) {
        NSMutableDictionary *m = [NSMutableDictionary dictionary];
        for (id x in Arr(Dict(json)[@"items_tierlists"])) [m addEntriesFromDictionary:TierMap(Dict(x)[@"tier"])];
        if (m.count) self->_acItemTier = m;
    }];
    [self loadLookupForSet:_metatftSet ?: @"TFTSet19" done:^(NSDictionary *lookup) {
        if (lookup.count && !self->_lookup.count) self->_lookup = lookup;
        [self getJSON:[NSString stringWithFormat:@"https://tftacademy.com/api/tierlist/comps?set=%@", set] referer:ref done:^(id json, NSString *err) {
            NSArray *guides = Arr(Dict(json)[@"guides"]);
            if (!guides.count) { done(nil, err ?: TFTL(@"không có dữ liệu", @"no data")); return; }
            NSArray *comps = [self buildAcademyComps:guides lookup:lookup.count ? lookup : (self->_lookup ?: @{})];
            if (comps.count) self->_academyPatch = [NSString stringWithFormat:@"Set %@", set];
            done(comps, comps.count ? nil : TFTL(@"không đọc được đội", @"could not read comps"));
        }];
    }];
}

- (NSArray *)buildAcademyComps:(NSArray *)guides lookup:(NSDictionary *)lookup {
    NSMutableDictionary *unitRef = [NSMutableDictionary dictionary], *itemRef = [NSMutableDictionary dictionary], *traitRef = [NSMutableDictionary dictionary], *augRef = [NSMutableDictionary dictionary];
    for (id u in Arr(lookup[@"units"])) unitRef[Str(Dict(u)[@"apiName"])] = u;
    for (id i in Arr(lookup[@"items"])) itemRef[Str(Dict(i)[@"apiName"])] = i;
    for (id t in Arr(lookup[@"traits"])) traitRef[Str(Dict(t)[@"apiName"])] = t;
    for (id a in Arr(lookup[@"augments"])) augRef[Str(Dict(a)[@"apiName"])] = a;
    NSString *(^img)(NSString *, NSString *) = ^NSString *(NSString *folder, NSString *api) {
        return [NSString stringWithFormat:@"https://cdn.metatft.com/file/metatft/%@/%@.png", folder, api.lowercaseString];
    };
    TFTMetaItem *(^makeItem)(NSString *) = ^TFTMetaItem *(NSString *ia) {
        TFTMetaItem *it = [TFTMetaItem new];
        it.key = ia;
        NSString *nm = Str(Dict(itemRef[ia])[@"name"]);
        it.name = nm.length ? nm : PrettyKey([[ia stringByReplacingOccurrencesOfString:@"DA_" withString:@""] stringByReplacingOccurrencesOfString:@"Component_" withString:@""]);
        it.imageURL = img(@"items", ia);
        it.tier = self->_acItemTier[ia] ?: @"";
        NSMutableArray *cps = [NSMutableArray array];
        for (id ck in Arr(Dict(itemRef[ia])[@"composition"])) {
            TFTMetaItem *ci = [TFTMetaItem new];
            ci.key = Str(ck);
            ci.name = Str(Dict(itemRef[ci.key])[@"name"]);
            ci.imageURL = img(@"items", ci.key);
            [cps addObject:ci];
        }
        it.components = cps;
        return it;
    };
    TFTMetaUnit *(^makeUnit)(NSDictionary *) = ^TFTMetaUnit *(NSDictionary *d) {
        NSString *api = Str(d[@"apiName"]);
        NSDictionary *ref = Dict(unitRef[api]);
        NSInteger cost = [ref[@"cost"] integerValue];
        if (!ref.count || cost < 1 || cost > 8) return nil;   // bỏ vật trang trí / triệu hồi trên bàn
        TFTMetaUnit *u = [TFTMetaUnit new];
        u.key = api;
        u.name = Str(ref[@"name"]);
        u.cost = cost;
        u.star = [d[@"stars"] integerValue];
        u.pos = d[@"boardIndex"] ? [d[@"boardIndex"] integerValue] : -1;
        u.imageURL = img(@"champions", api);
        u.unlock = UnlockText(ref);
        NSMutableArray *its = [NSMutableArray array];
        for (id ik in Arr(d[@"items"])) if (Str(ik).length) [its addObject:makeItem(Str(ik))];
        u.items = its;
        return u;
    };
    NSArray *styleNames = @[@"", @"bronze", @"silver", @"gold", @"chromatic", @"chromatic", @"unique"];
    NSArray *tierOrder = @[@"S", @"A", @"B", @"C", @"X"];
    // Việt hoá tên đội (TFT Academy viết tiếng Anh): đổi tên tộc/hệ, tướng sang tên trong game theo ngôn ngữ đang chọn.
    NSMutableDictionary<NSString *, NSString *> *glossary = [NSMutableDictionary dictionary];
    if (!TFTIsEnglish()) {
        for (id t in Arr(lookup[@"traits"])) { NSString *en = Str(Dict(t)[@"en_name"]), *vi = Str(Dict(t)[@"name"]); if (en.length > 2 && vi.length && ![en isEqualToString:vi]) glossary[en] = vi; }
        for (id u in Arr(lookup[@"units"])) { NSString *en = Str(Dict(u)[@"en_name"]), *vi = Str(Dict(u)[@"name"]); if (en.length > 2 && vi.length && ![en isEqualToString:vi]) glossary[en] = vi; }
        for (id it in Arr(lookup[@"items"])) { NSString *en = Str(Dict(it)[@"en_name"]), *vi = Str(Dict(it)[@"name"]); if (en.length > 4 && vi.length && ![en isEqualToString:vi] && !glossary[en]) glossary[en] = vi; }
        [glossary addEntriesFromDictionary:@{@"Flex": @"Linh Hoạt", @"Hero Augment": @"Lõi Anh Hùng", @"Max Cap": @"Đội Tối Đa", @"Carry": @"Chủ Lực"}];
    }
    NSArray *gKeys = [glossary.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) { return a.length > b.length ? NSOrderedAscending : (a.length < b.length ? NSOrderedDescending : NSOrderedSame); }];
    NSString *(^localName)(NSString *) = ^NSString *(NSString *n) {
        NSMutableString *m = [n mutableCopy];
        for (NSString *k in gKeys) {
            NSString *pat = [NSString stringWithFormat:@"(?<![\\p{L}])%@(?![\\p{L}])", [NSRegularExpression escapedPatternForString:k]];
            NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pat options:NSRegularExpressionCaseInsensitive error:nil];
            [re replaceMatchesInString:m options:0 range:NSMakeRange(0, m.length) withTemplate:[NSRegularExpression escapedTemplateForString:glossary[k]]];
        }
        return m;
    };
    NSMutableArray *out = [NSMutableArray array];
    for (id gObj in guides) {
        NSDictionary *g = Dict(gObj);
        if (g[@"isPublic"] && ![g[@"isPublic"] boolValue]) continue;   // bài dành cho Academy+
        NSMutableArray *units = [NSMutableArray array];
        for (id x in Arr(g[@"finalComp"])) { TFTMetaUnit *u = makeUnit(Dict(x)); if (u) [units addObject:u]; }
        if (units.count < 4) continue;
        TFTMetaComp *c = [TFTMetaComp new];
        c.source = @"TFT Academy";
        c.compId = [@"academy:" stringByAppendingString:Str(g[@"compSlug"]).length ? Str(g[@"compSlug"]) : Str(g[@"id"])];
        c.name = localName(Str(g[@"metaTitle"]).length ? Str(g[@"metaTitle"]) : Str(g[@"title"]));
        NSString *tier = Str(g[@"tier"]);
        c.tier = [tier isEqualToString:@"X"] ? @"C" : tier;   // X = tình huống: xếp cuối
        c.tag = [tier isEqualToString:@"X"] ? TFTL(@"Tình huống", @"Situational") : @"";
        NSString *style = Str(g[@"style"]);
        NSString *lsty = style.lowercaseString;
        if ([lsty containsString:@"reroll"]) {   // "2-Cost Reroll" → Reroll L6
            NSInteger costN = [style integerValue];
            c.levelling = costN >= 1 && costN <= 3 ? [NSString stringWithFormat:@"Reroll L%ld · %@", (long)(costN + 4), style] : style;
        } else c.levelling = style;
        c.difficulty = Str(g[@"difficulty"]);
        c.units = units;
        NSMutableArray *early = [NSMutableArray array];
        for (id x in Arr(g[@"earlyComp"])) { TFTMetaUnit *u = makeUnit(Dict(x)); if (u) [early addObject:u]; }
        c.earlyUnits = early.count ? early : nil;
        NSMutableDictionary *lb = [NSMutableDictionary dictionary];
        lb[@(MIN(10, MAX(7, (NSInteger)units.count)))] = units;
        if (early.count >= 3 && early.count <= 6) lb[@(MAX(4, (NSInteger)early.count))] = early;
        c.levelBoards = lb;
        NSMutableArray *car = [NSMutableArray array];
        for (id x in Arr(g[@"carousel"])) if (Str(Dict(x)[@"apiName"]).length) [car addObject:makeItem(Str(Dict(x)[@"apiName"]))];
        c.carousel = car.count ? car : nil;
        NSMutableArray *augs = [NSMutableArray array], *augKeys = [NSMutableArray array];
        for (id x in Arr(g[@"augments"])) {
            NSString *api = Str(Dict(x)[@"apiName"]);
            if (!api.length || [Dict(x)[@"disabled"] boolValue]) continue;
            NSString *n = Str(Dict(augRef[api])[@"name"]);
            [augs addObject:n.length ? n : PrettyKey([api stringByReplacingOccurrencesOfString:@"DA_" withString:@""])];
            [augKeys addObject:[api hasPrefix:@"DA_"] ? [api substringFromIndex:3] : api];
        }
        c.augments = augs;
        c.augmentKeys = augKeys;
        NSMutableArray *tips = [NSMutableArray array];
        for (id x in Arr(g[@"tips"])) {
            NSString *tip = Str(Dict(x)[@"tip"]);
            if (tip.length) [tips addObject:[NSString stringWithFormat:@"%@: %@", Str(Dict(x)[@"stage"]), tip]];
        }
        if (Str(g[@"augmentsTip"]).length) [tips addObject:[@"Augments: " stringByAppendingString:Str(g[@"augmentsTip"])]];
        c.tips = tips.count ? tips : nil;
        // Tộc/hệ đang kích hoạt: đếm theo tướng trên bàn cuối.
        NSMutableDictionary<NSString *, NSNumber *> *count = [NSMutableDictionary dictionary];
        for (TFTMetaUnit *u in units) {
            NSMutableSet *seen = [NSMutableSet set];
            for (id ta in Arr(Dict(unitRef[u.key])[@"traitApiNames"])) {
                if ([seen containsObject:Str(ta)]) continue;
                [seen addObject:Str(ta)];
                count[Str(ta)] = @([count[Str(ta)] integerValue] + 1);
            }
            for (TFTMetaItem *it in u.items) if ([it.key.lowercaseString containsString:@"emblem"]) {
                NSString *ta = [[it.key stringByReplacingOccurrencesOfString:@"_Emblem" withString:@""] stringByReplacingOccurrencesOfString:@"Emblem" withString:@""];
                if (traitRef[ta]) count[ta] = @([count[ta] integerValue] + 1);
            }
        }
        NSMutableArray *traits = [NSMutableArray array];
        for (NSString *ta in count) {
            NSDictionary *tr = Dict(traitRef[ta]);
            NSInteger n = count[ta].integerValue, styleN = 0;
            for (id e in Arr(tr[@"effects"])) if ([Dict(e)[@"minUnits"] integerValue] <= n) styleN = MAX(styleN, [Dict(e)[@"style"] integerValue]);
            if (styleN <= 0 || styleN >= (NSInteger)styleNames.count) continue;
            TFTMetaTrait *t = [TFTMetaTrait new];
            t.key = ta;
            t.name = Str(tr[@"name"]).length ? Str(tr[@"name"]) : ta;
            t.style = [Str(tr[@"type"]) isEqualToString:@"unique"] ? @"unique" : styleNames[styleN];
            t.count = n;
            t.imageURL = img(@"traits", ta);
            [traits addObject:t];
        }
        c.traits = SortTraits(traits);
        [out addObject:c];
    }
    [out sortUsingComparator:^NSComparisonResult(TFTMetaComp *a, TFTMetaComp *b) {
        NSUInteger ia = [tierOrder indexOfObject:a.tier], ib = [tierOrder indexOfObject:b.tier];
        if ([a.tag length] != [b.tag length]) return a.tag.length < b.tag.length ? NSOrderedAscending : NSOrderedDescending;
        return ia < ib ? NSOrderedAscending : (ia > ib ? NSOrderedDescending : NSOrderedSame);
    }];
    return out;
}

#pragma mark lolchess.gg

- (void)fetchLolchess:(void (^)(NSArray *, NSString *, NSString *))done {
    [self get:[@"https://lolchess.gg/meta?hl=" stringByAppendingString:TFTLangCode()] referer:nil done:^(NSData *data, NSString *err) {
        if (!data) { done(nil, nil, err); return; }
        NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        NSRange tag = [html rangeOfString:@"id=\"__NEXT_DATA__\""];
        if (tag.location == NSNotFound) { done(nil, nil, TFTL(@"không thấy dữ liệu trang", @"page data not found")); return; }
        NSRange gt = [html rangeOfString:@">" options:0 range:NSMakeRange(NSMaxRange(tag), html.length - NSMaxRange(tag))];
        NSRange end = [html rangeOfString:@"</script>" options:0 range:NSMakeRange(NSMaxRange(gt), html.length - NSMaxRange(gt))];
        if (gt.location == NSNotFound || end.location == NSNotFound) { done(nil, nil, TFTL(@"dữ liệu trang hỏng", @"page data broken")); return; }
        NSString *json = [html substringWithRange:NSMakeRange(NSMaxRange(gt), end.location - NSMaxRange(gt))];
        NSDictionary *root = Dict([NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil]);
        NSArray *queries = Arr(Dict(Dict(Dict(root[@"props"])[@"pageProps"])[@"dehydratedState"])[@"queries"]);

        NSMutableDictionary *champs = [NSMutableDictionary dictionary], *items = [NSMutableDictionary dictionary], *traitRefs = [NSMutableDictionary dictionary];
        NSArray *decks = @[];
        NSString *patch = @"";
        for (id q in queries) {
            NSString *k = Str([Arr(Dict(q)[@"queryKey"]) firstObject]);
            NSDictionary *d = Dict(Dict(Dict(q)[@"state"])[@"data"]);
            if ([k isEqualToString:@"championRefs"]) {
                for (id c in Arr(d[@"champions"])) champs[Str(Dict(c)[@"key"])] = c;
            } else if ([k isEqualToString:@"traitsRefs"]) {
                for (id t in Arr(d[@"traits"])) traitRefs[Str(Dict(t)[@"key"])] = t;
            } else if ([k isEqualToString:@"itemRefs"]) {
                for (id i in Arr(d[@"items"])) items[Str(Dict(i)[@"key"])] = i;
            } else if ([k isEqualToString:@"getGuideDecks"]) {
                decks = Arr(d[@"guideDecks"]);
                for (id gd in Arr(d[@"guides"])) {
                    if ([Str(Dict(gd)[@"key"]) isEqualToString:@"live"]) patch = Str(Dict(gd)[@"name"]);
                }
            }
        }
        if (champs.count || items.count) {
            self->_lcChamps = champs.allValues;
            self->_lcItems = items.allValues;
            NSDictionary *refs = @{@"c": self->_lcChamps ?: @[], @"i": self->_lcItems ?: @[]};
            NSData *rd = [NSJSONSerialization dataWithJSONObject:refs options:0 error:nil];
            [rd writeToURL:[self lolchessRefsURL] atomically:YES];
        }
        NSMutableArray *out = [NSMutableArray array];
        for (id deckObj in decks) {
            NSDictionary *deck = Dict(deckObj);
            TFTMetaComp *c = [TFTMetaComp new];
            c.source = @"lolchess";
            c.name = Str(deck[@"name"]);
            c.compId = [@"lolchess:" stringByAppendingString:c.name];
            c.tier = Str(deck[@"tier"]);
            c.tag = [Str(deck[@"tag"]) uppercaseString];
            c.cost = [deck[@"cost"] integerValue];
            NSMutableArray *units = [NSMutableArray array];
            for (id slotObj in Arr(Dict(deck[@"data"])[@"slots"])) {
                NSDictionary *slot = Dict(slotObj);
                NSDictionary *ref = Dict(champs[Str(slot[@"champion"])]);
                if (!ref.count || [ref[@"isHidden"] boolValue]) continue;
                TFTMetaUnit *u = [TFTMetaUnit new];
                u.key = Str(ref[@"key"]);
                u.name = Str(ref[@"name"]);
                u.imageURL = Str(ref[@"imageUrl"]);
                u.cost = [[Arr(ref[@"cost"]) firstObject] integerValue];
                u.star = [slot[@"star"] integerValue];
                u.pos = slot[@"index"] ? [slot[@"index"] integerValue] : -1;
                u.unlock = UnlockText(ref);
                NSMutableArray *its = [NSMutableArray array];
                for (id ik in Arr(slot[@"items"])) {
                    NSDictionary *ir = Dict(items[Str(ik)]);
                    TFTMetaItem *it = [TFTMetaItem new];
                    it.key = Str(ik);
                    it.name = ir.count ? Str(ir[@"name"]) : Str(ik);
                    it.imageURL = Str(ir[@"imageUrl"]);
                    NSMutableArray *cps = [NSMutableArray array];
                    for (id ck in Arr(ir[@"compositions"])) {
                        NSDictionary *cr = Dict(items[Str(ck)]);
                        TFTMetaItem *ci = [TFTMetaItem new];
                        ci.key = Str(ck);
                        ci.name = cr.count ? Str(cr[@"name"]) : PrettyKey(Str(ck));
                        ci.imageURL = Str(cr[@"imageUrl"]);
                        [cps addObject:ci];
                    }
                    it.components = cps;
                    [its addObject:it];
                }
                u.items = its;
                [units addObject:u];
            }
            if (units.count == 0) continue;
            c.units = units;
            // Tộc/hệ kích hoạt: đếm từ tướng ra sân (mỗi tướng tính 1 lần), so với mốc trong traitsRefs.
            NSMutableDictionary<NSString *, NSNumber *> *tc = [NSMutableDictionary dictionary];
            NSMutableSet *seenUnit = [NSMutableSet set];
            for (id slotObj in Arr(Dict(deck[@"data"])[@"slots"])) {
                NSString *ck = Str(Dict(slotObj)[@"champion"]);
                if ([seenUnit containsObject:ck]) continue;
                [seenUnit addObject:ck];
                for (id t in Arr(Dict(champs[ck])[@"traits"])) tc[Str(t)] = @([tc[Str(t)] integerValue] + 1);
            }
            NSMutableArray *traits = [NSMutableArray array];
            for (NSString *tk in tc) {
                NSDictionary *tr = Dict(traitRefs[tk]);
                NSInteger n = [tc[tk] integerValue];
                NSString *style = @"";
                for (id st in Arr(tr[@"styles"])) {
                    NSInteger mn = [Dict(st)[@"min"] integerValue];
                    if (n >= mn) style = Str(Dict(st)[@"style"]);
                }
                if (!style.length) continue;
                TFTMetaTrait *t = [TFTMetaTrait new];
                t.key = tk; t.name = Str(tr[@"name"]); t.count = n; t.style = style;
                t.imageURL = [NSString stringWithFormat:@"https://cdn.metatft.com/file/metatft/traits/%@.png", Str(tr[@"ingameKey"]).lowercaseString];
                [traits addObject:t];
            }
            c.traits = SortTraits(traits);
            NSMutableArray *aug = [NSMutableArray array], *ak = [NSMutableArray array];
            for (id a in Arr(Dict(deck[@"data"])[@"augments"])) { [aug addObject:PrettyKey(Str(a))]; [ak addObject:Str(a)]; }
            c.augments = aug;
            c.augmentKeys = ak;
            int target = 8; NSString *label = @"";
            [c rollStyle:&target label:&label];
            c.levelling = [label componentsSeparatedByString:@" · "].firstObject ?: @"";
            [out addObject:c];
        }
        done(out.count ? out : nil, patch, out.count ? nil : TFTL(@"không đọc được đội hình", @"could not read comps"));
    }];
}

#pragma mark metatft.com

- (void)loadLookupForSet:(NSString *)set done:(void (^)(NSDictionary *lookup))done {
    NSURL *cache = [self lookupURLForSet:set];
    NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:cache.path error:nil];
    NSDate *mod = attrs.fileModificationDate;
    NSData *cached = [NSData dataWithContentsOfURL:cache];
    if (cached && mod && -[mod timeIntervalSinceNow] < 86400) {
        done(Dict([NSJSONSerialization JSONObjectWithData:cached options:0 error:nil]));
        return;
    }
    NSString *url = [NSString stringWithFormat:@"https://data.metatft.com/lookups/%@_latest_%@.json", set, TFTIsEnglish() ? @"en_us" : @"vi_vn"];
    [self get:url referer:@"https://www.metatft.com/comps" done:^(NSData *data, NSString *err) {
        (void)err;
        if (data) [data writeToURL:cache atomically:YES];
        NSData *use = data ?: cached;
        done(use ? Dict([NSJSONSerialization JSONObjectWithData:use options:0 error:nil]) : @{});
    }];
}

- (void)fetchMetaTFT:(void (^)(NSArray *, NSString *, NSString *))done {
    NSString *ref = @"https://www.metatft.com/comps";
    [self getJSON:@"https://api-hc.metatft.com/tft-comps-api/comps_data?queue=1100" referer:ref done:^(id cdJSON, NSString *err1) {
        NSDictionary *cd = Dict(Dict(Dict(cdJSON)[@"results"])[@"data"]);
        if (!cd.count) { done(nil, nil, err1 ?: TFTL(@"không có dữ liệu đội hình", @"no comp data")); return; }
        NSString *set = Str(cd[@"tft_set"]);
        if (!set.length) set = @"TFTSet19";
        NSString *statsURL = @"https://api-hc.metatft.com/tft-comps-api/comps_stats?queue=1100&patch=current&days=3&rank=CHALLENGER,DIAMOND,EMERALD,GRANDMASTER,MASTER,PLATINUM&permit_filter_adjustment=true";
        [self getJSON:statsURL referer:ref done:^(id csJSON, NSString *err2) {
            NSDictionary *cs = Dict(csJSON);
            if (!cs.count) { done(nil, nil, err2 ?: TFTL(@"không có số liệu", @"no stats")); return; }
            self->_metatftSet = set;
            [self loadLookupForSet:set done:^(NSDictionary *lookup) {
                self->_lookup = lookup;
                NSArray *comps = [self buildMetaTFTComps:cd stats:cs lookup:lookup];
                NSDictionary *rp = Dict(cs[@"resolved_patch"]);
                NSString *patch = Str(rp[@"patch"]);
                if (patch.length) patch = [patch stringByAppendingString:Str(rp[@"b_patch_version"])];
                done(comps.count ? comps : nil, patch, comps.count ? nil : TFTL(@"không đọc được đội hình", @"could not read comps"));
            }];
        }];
    }];
}

- (NSArray *)buildMetaTFTComps:(NSDictionary *)cd stats:(NSDictionary *)cs lookup:(NSDictionary *)lookup {
    NSMutableDictionary *unitRef = [NSMutableDictionary dictionary];
    for (id u in Arr(lookup[@"units"])) unitRef[Str(Dict(u)[@"apiName"])] = u;
    NSMutableDictionary *itemRef = [NSMutableDictionary dictionary];
    for (id i in Arr(lookup[@"items"])) itemRef[Str(Dict(i)[@"apiName"])] = i;
    NSMutableDictionary *traitRef = [NSMutableDictionary dictionary];
    for (id t in Arr(lookup[@"traits"])) traitRef[Str(Dict(t)[@"apiName"])] = t;

    double total = 0;
    NSMutableDictionary *stats = [NSMutableDictionary dictionary];
    for (id r in Arr(cs[@"results"])) {
        NSString *cl = Str(Dict(r)[@"cluster"]);
        NSArray *places = Arr(Dict(r)[@"places"]);
        if (cl.length == 0) { total = [places.firstObject doubleValue]; continue; }
        stats[cl] = places;
    }

    NSString *(^unitName)(NSString *) = ^NSString *(NSString *api) {
        NSString *n = Str(Dict(unitRef[api])[@"name"]);
        if (n.length) return n;
        NSString *s = [api stringByReplacingOccurrencesOfString:@"DA_19_" withString:@""];
        s = [s stringByReplacingOccurrencesOfString:@"DA_" withString:@""];
        return [s stringByReplacingOccurrencesOfString:@"19" withString:@""];
    };
    NSString *(^img)(NSString *, NSString *) = ^NSString *(NSString *folder, NSString *api) {
        return [NSString stringWithFormat:@"https://cdn.metatft.com/file/metatft/%@/%@.png", folder, api.lowercaseString];
    };

    NSMutableArray *out = [NSMutableArray array];
    NSDictionary *details = Dict(cd[@"cluster_details"]);
    for (NSString *clusterId in details) {
        NSDictionary *c = Dict(details[clusterId]);
        NSArray *places = stats[clusterId];
        if (places.count < 9) continue;
        double count = [places[8] doubleValue];
        if (count <= 0 || (total > 0 && count < total * 0.0015)) continue;
        double sum = 0, top4 = 0;
        for (int i = 0; i < 8; i++) {
            double p = [places[i] doubleValue];
            sum += (i + 1) * p;
            if (i < 4) top4 += p;
        }
        TFTMetaComp *comp = [TFTMetaComp new];
        comp.source = @"MetaTFT";
        comp.compId = [@"metatft:" stringByAppendingString:clusterId];
        comp.avgPlace = sum / count;
        comp.top4Rate = top4 / count;
        comp.winRate = [places[0] doubleValue] / count;
        comp.games = (NSInteger)count;
        comp.pickRate = total > 0 ? count * 8.0 / total : 0;
        comp.tier = comp.avgPlace <= 4.25 ? @"S" : (comp.avgPlace <= 4.45 ? @"A" : (comp.avgPlace <= 4.65 ? @"B" : @"C"));

        // Tên: tướng chính + tộc/hệ (giống MetaTFT, vd "Thresh Cổ Điển").
        NSMutableArray *unitParts = [NSMutableArray array], *traitParts = [NSMutableArray array];
        for (id nObj in Arr(c[@"name"])) {
            NSDictionary *n = Dict(nObj);
            NSString *api = Str(n[@"name"]);
            if ([Str(n[@"type"]) isEqualToString:@"unit"]) [unitParts addObject:unitName(api)];
            else {
                NSString *tn = Str(Dict(traitRef[api])[@"name"]);
                [traitParts addObject:tn.length ? tn : PrettyKey([[api stringByReplacingOccurrencesOfString:@"DA_" withString:@""] stringByReplacingOccurrencesOfString:@"19" withString:@""])];
            }
        }
        comp.name = [[unitParts arrayByAddingObjectsFromArray:traitParts] componentsJoinedByString:@" "];
        if (!comp.name.length) comp.name = [TFTL(@"Đội #", @"Comp #") stringByAppendingString:clusterId];

        NSString *lv = Str(c[@"levelling"]);
        if ([lv hasPrefix:@"lvl "]) lv = [@"Reroll L" stringByAppendingString:[lv substringFromIndex:4]];
        else if ([lv isEqualToString:@"Standard"]) lv = TFTL(@"Tiêu chuẩn · L8", @"Standard · L8");
        comp.levelling = lv;

        NSMutableDictionary *buildFor = [NSMutableDictionary dictionary];
        for (id bObj in Arr(c[@"builds"])) {
            NSDictionary *b = Dict(bObj);
            NSString *u = Str(b[@"unit"]);
            if (!buildFor[u]) buildFor[u] = Arr(b[@"buildName"]);
        }
        NSMutableArray *units = [NSMutableArray array];
        for (NSString *raw in [Str(c[@"units_string"]) componentsSeparatedByString:@","]) {
            NSString *api = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (!api.length) continue;
            TFTMetaUnit *u = [TFTMetaUnit new];
            u.key = api;
            u.name = unitName(api);
            u.cost = [Dict(unitRef[api])[@"cost"] integerValue];
            u.imageURL = img(@"champions", api);
            u.unlock = UnlockText(Dict(unitRef[api]));
            NSMutableArray *its = [NSMutableArray array];
            for (id ik in Arr(buildFor[api])) {
                NSString *ia = Str(ik);
                TFTMetaItem *it = [TFTMetaItem new];
                it.key = ia;
                NSString *nm = Str(Dict(itemRef[ia])[@"name"]);
                it.name = nm.length ? nm : PrettyKey([ia stringByReplacingOccurrencesOfString:@"DA_" withString:@""]);
                it.imageURL = img(@"items", ia);
                NSMutableArray *cps = [NSMutableArray array];
                for (id ck in Arr(Dict(itemRef[ia])[@"composition"])) {
                    NSString *ca = Str(ck);
                    TFTMetaItem *ci = [TFTMetaItem new];
                    ci.key = ca;
                    NSString *cn = Str(Dict(itemRef[ca])[@"name"]);
                    ci.name = cn.length ? cn : PrettyKey([ca stringByReplacingOccurrencesOfString:@"DA_" withString:@""]);
                    ci.imageURL = img(@"items", ca);
                    [cps addObject:ci];
                }
                it.components = cps;
                [its addObject:it];
            }
            u.items = its;
            [units addObject:u];
        }
        [units sortUsingComparator:^NSComparisonResult(TFTMetaUnit *a, TFTMetaUnit *b) {
            if (a.cost != b.cost) return a.cost < b.cost ? NSOrderedAscending : NSOrderedDescending;
            if (a.items.count != b.items.count) return a.items.count < b.items.count ? NSOrderedAscending : NSOrderedDescending;
            return [a.name compare:b.name];
        }];
        comp.units = units;
        comp.augments = @[];
        comp.augmentKeys = @[];
        NSMutableArray *traits = [NSMutableArray array];
        NSArray *styleNames = @[@"", @"bronze", @"silver", @"gold", @"chromatic"];
        for (NSString *raw in [Str(c[@"traits_string"]) componentsSeparatedByString:@","]) {
            NSString *tok = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            NSRange us = [tok rangeOfString:@"_" options:NSBackwardsSearch];
            if (!tok.length || us.location == NSNotFound) continue;
            NSString *api = [tok substringToIndex:us.location];
            NSInteger lvl = [[tok substringFromIndex:us.location + 1] integerValue];
            NSDictionary *tr = Dict(traitRef[api]);
            TFTMetaTrait *t = [TFTMetaTrait new];
            t.key = api;
            t.name = Str(tr[@"name"]).length ? Str(tr[@"name"]) : api;
            BOOL unique = [Str(tr[@"type"]) isEqualToString:@"unique"];
            t.style = unique ? @"unique" : (lvl >= 0 && lvl < (NSInteger)styleNames.count ? styleNames[lvl] : @"gold");
            if (!t.style.length) continue;
            t.count = lvl;
            t.imageURL = [NSString stringWithFormat:@"https://cdn.metatft.com/file/metatft/traits/%@.png", api.lowercaseString];
            [traits addObject:t];
        }
        comp.traits = SortTraits(traits);
        if (units.count) [out addObject:comp];
    }
    [out sortUsingComparator:^NSComparisonResult(TFTMetaComp *a, TFTMetaComp *b) {
        return a.avgPlace < b.avgPlace ? NSOrderedAscending : (a.avgPlace > b.avgPlace ? NSOrderedDescending : NSOrderedSame);
    }];
    return out;
}

#pragma mark Level guide

static NSArray<NSString *> *SplitAmp(NSString *s) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *p in [s componentsSeparatedByString:@"&"]) {
        NSString *t = [p stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (t.length) [out addObject:t];
    }
    return out;
}

static NSString *NormName(NSString *n) {
    NSString *s = [n.lowercaseString stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil];
    NSMutableString *o = [NSMutableString string];
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if ([NSCharacterSet.alphanumericCharacterSet characterIsMember:c]) [o appendFormat:@"%C", c];
    }
    return o;
}

- (TFTMetaUnit *)copyUnit:(TFTMetaUnit *)u keepItems:(BOOL)items {
    TFTMetaUnit *c = [TFTMetaUnit new];
    c.key = u.key; c.name = u.name; c.imageURL = u.imageURL; c.cost = u.cost; c.star = u.star;
    c.pos = u.pos; c.role = u.role; c.unlock = u.unlock;
    c.items = items ? u.items : @[];
    return c;
}


#pragma mark Board positions

static BOOL HasTankItem(TFTMetaUnit *u) {
    for (TFTMetaItem *i in u.items) {
        NSString *k = i.key.lowercaseString;
        for (NSString *t in @[@"warmog", @"gargoyle", @"ironwill", @"redemption", @"crownguard", @"bramble", @"sunfire",
                              @"evenshroud", @"spiritvisage", @"dragonsclaw", @"steadfast", @"fimbulwinter", @"adaptivehelm"]) {
            if ([k containsString:t]) return YES;
        }
    }
    return NO;
}

- (NSURL *)lolchessRefsURL {
    NSURL *dir = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    return [dir URLByAppendingPathComponent:[NSString stringWithFormat:@"lolchess_refs_%@.json", TFTLangCode()]];
}

- (void)loadLolchessRefsIfNeeded {
    if (_lcChamps.count) return;
    NSData *d = [NSData dataWithContentsOfURL:[self lolchessRefsURL]];
    NSDictionary *r = d ? Dict([NSJSONSerialization JSONObjectWithData:d options:0 error:nil]) : @{};
    _lcChamps = Arr(r[@"c"]);
    _lcItems = Arr(r[@"i"]);
}

static NSString *LcRole(NSString *r) {
    NSString *l = r.lowercaseString;
    return [l containsString:@"tank"] ? @"tank" : ([l containsString:@"assassin"] || [l containsString:@"reaper"]) ? @"assassin" :
           [l containsString:@"fighter"] ? @"fighter" : @"carry";
}

// Đồ gợi ý cho tướng (lolchess: recommendItems), so khớp theo tên.
- (NSArray<NSString *> *)recommendedItemKeysForChampionName:(NSString *)name {
    [self loadLolchessRefsIfNeeded];
    for (id x in _lcChamps) {
        NSDictionary *c = Dict(x);
        if ([Str(c[@"name"]) caseInsensitiveCompare:name] == NSOrderedSame) {
            NSMutableArray *out = [NSMutableArray array];
            for (id k in Arr(c[@"recommendItems"])) [out addObject:Str(k)];
            return out;
        }
    }
    return @[];
}

- (NSDictionary<NSString *, NSArray<NSNumber *> *> *)traitBreakpoints {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (id x in Arr(_lookup[@"traits"])) {
        NSDictionary *t = Dict(x);
        NSMutableArray *mins = [NSMutableArray array];
        for (id e in Arr(t[@"effects"])) { NSInteger m = [Dict(e)[@"minUnits"] integerValue]; if (m > 0) [mins addObject:@(m)]; }
        if (Str(t[@"name"]).length && mins.count) out[Str(t[@"name"])] = mins;
    }
    return out;
}

- (void)ensureLookup:(void (^)(void))done {
    [self loadLolchessRefsIfNeeded];
    if (!_augGlobal) {
        [self getJSON:@"https://api-hc.metatft.com/tft-stat-api/augments_tiers" referer:@"https://www.metatft.com/augments" done:^(id json, NSString *err) {
            NSArray *list = Arr(Dict(Dict(Dict(json)[@"content"])[@"content"])[@"tierList"]);
            if (list.count) self->_augGlobal = list;
        }];
    }
    if (_lookup.count) { dispatch_async(dispatch_get_main_queue(), ^{ done(); }); return; }
    [self loadLookupForSet:_metatftSet ?: @"TFTSet19" done:^(NSDictionary *lookup) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (lookup.count) self->_lookup = lookup;
            done();
        });
    }];
}

- (NSString *)augmentRarityForAPI:(NSString *)api {
    @synchronized (self) {
        if (!_rarityByAPI.count && _lookup.count) {
            NSMutableDictionary *m = [NSMutableDictionary dictionary];
            for (id x in Arr(_lookup[@"augments"])) {
                NSDictionary *a = Dict(x);
                NSString *r = Str(a[@"rarity"]);
                if (!r.length) continue;
                if (Str(a[@"apiName"]).length) m[Str(a[@"apiName"]).lowercaseString] = r;
                NSString *ic = Str(a[@"icon"]).lastPathComponent.stringByDeletingPathExtension.lowercaseString;
                if (ic.length && !m[ic]) m[ic] = r;
            }
            _rarityByAPI = m;
        }
        NSString *k = api.lowercaseString;
        return _rarityByAPI[k] ?: ([k hasPrefix:@"da_"] ? nil : _rarityByAPI[[@"da_" stringByAppendingString:k]]);
    }
}

- (NSArray<NSDictionary *> *)allAugments {
    NSMutableDictionary *tierOf = [NSMutableDictionary dictionary];
    for (id tierObj in _augGlobal) {
        NSString *label = Str(Dict(tierObj)[@"label"]);
        for (id x in Arr(Dict(tierObj)[@"content"])) tierOf[Str(Dict(x)[@"id"])] = label;
    }
    NSMutableArray *out = [NSMutableArray array];
    for (id x in Arr(_lookup[@"augments"])) {
        NSDictionary *a = Dict(x);
        NSString *name = Str(a[@"name"]), *api = Str(a[@"apiName"]);
        if (name.length < 3) continue;
        [out addObject:@{@"name": name, @"key": [api hasPrefix:@"DA_"] ? [api substringFromIndex:3] : api,
                         @"rarity": Str(a[@"rarity"]), @"tier": _acAugTier[api] ?: (tierOf[api] ?: @""), @"api": api, @"desc": TFTFormatGameText(Str(a[@"desc"]), a) ?: @""}];
    }
    return out;
}

- (NSArray<NSDictionary *> *)allChampions {
    NSMutableArray *out = [NSMutableArray array];
    NSMutableSet *names = [NSMutableSet set];
    for (id x in Arr(_lookup[@"units"])) {
        NSDictionary *d = Dict(x);
        NSInteger cost = [d[@"cost"] integerValue];
        NSString *name = Str(d[@"name"]), *key = Str(d[@"apiName"]);
        if (cost < 1 || cost > 8 || name.length < 2 || !Arr(d[@"traits"]).count) continue;   // gồm cả tướng đặc biệt giá 7 (mở khoá)
        NSString *tags = [[Arr(d[@"roleTags"]) componentsJoinedByString:@" "] stringByAppendingString:Str(d[@"role"])].lowercaseString;
        NSString *role = [tags containsString:@"tank"] ? @"tank" : [tags containsString:@"assassin"] ? @"assassin" :
                         [tags containsString:@"fighter"] ? @"fighter" : @"carry";
        NSString *trait = Str([Arr(d[@"traits"]) firstObject]);
        [out addObject:@{@"name": name, @"key": key, @"cost": @(cost), @"role": role, @"unlock": UnlockText(d), @"trait": trait,
                         @"image": [NSString stringWithFormat:@"https://cdn.metatft.com/file/metatft/champions/%@.png", key.lowercaseString]}];
        [names addObject:name.lowercaseString];
    }
    // Bổ sung từ lolchess.gg: tướng MetaTFT chưa có (hoặc khi MetaTFT chưa tải được).
    [self loadLolchessRefsIfNeeded];
    for (id x in _lcChamps) {
        NSDictionary *c = Dict(x);
        NSString *name = Str(c[@"name"]);
        NSInteger cost = [[Arr(c[@"cost"]) firstObject] integerValue];
        if (name.length < 2 || cost < 1 || cost > 8 || [c[@"isHidden"] boolValue] || [names containsObject:name.lowercaseString]) continue;
        [names addObject:name.lowercaseString];
        NSString *unlock = [c[@"unlock"] isKindOfClass:NSDictionary.class] ? TFTFormatGameText(Str(c[@"unlock"][@"desc"]), @{}) : @"";
        [out addObject:@{@"name": name, @"key": Str(c[@"key"]), @"cost": @(cost), @"role": LcRole(Str(c[@"role"])), @"image": Str(c[@"imageUrl"]),
                         @"unlock": unlock ?: @"", @"trait": @""}];
    }
    return out;
}

// Vai trò từ bảng tra MetaTFT (Role.Tank / Fighter / Assassin / Caster / Marksman).
- (NSString *)roleForUnit:(TFTMetaUnit *)u {
    if (u.role.length) return u.role;
    NSString *want = NormName(u.name);
    for (id x in Arr(_lookup[@"units"])) {
        NSDictionary *d = Dict(x);
        BOOL match = [Str(d[@"apiName"]) isEqualToString:u.key] || [NormName(Str(d[@"name"])) isEqualToString:want];
        if (!match) continue;
        NSString *tags = [[Arr(d[@"roleTags"]) componentsJoinedByString:@" "] stringByAppendingString:Str(d[@"role"])].lowercaseString;
        if ([tags containsString:@"tank"]) return @"tank";
        if ([tags containsString:@"assassin"]) return @"assassin";
        if ([tags containsString:@"fighter"]) return @"fighter";
        if ([tags containsString:@"caster"] || [tags containsString:@"marksman"] || [tags containsString:@"specialist"]) return @"carry";
        break;
    }
    if (HasTankItem(u)) return @"tank";
    return @"";
}

- (NSDictionary<NSString *, NSNumber *> *)positionHintsFor:(TFTMetaComp *)comp {
    NSMutableDictionary *h = [NSMutableDictionary dictionary];
    TFTMetaComp *src = comp;
    BOOL has = NO;
    for (TFTMetaUnit *u in comp.units) if (u.pos >= 0) has = YES;
    if (!has) {
        // đội MetaTFT: mượn cách xếp của đội lolchess giống nhất
        NSMutableSet *mine = [NSMutableSet set];
        for (TFTMetaUnit *u in comp.units) [mine addObject:NormName(u.name)];
        double best = 0; src = nil;
        for (TFTMetaComp *c in _lolchess) {
            NSMutableSet *o = [NSMutableSet set];
            for (TFTMetaUnit *u in c.units) [o addObject:NormName(u.name)];
            NSMutableSet *i = [mine mutableCopy]; [i intersectSet:o];
            NSMutableSet *un = [mine mutableCopy]; [un unionSet:o];
            double j = un.count ? (double)i.count / un.count : 0;
            if (j > best) { best = j; src = c; }
        }
        if (best < 0.3) src = nil;
    }
    for (TFTMetaUnit *u in src.units) if (u.pos >= 0 && u.pos < 28) h[NormName(u.name)] = @(u.pos);
    return h;
}

// Xếp tướng vào ô: theo gợi ý lolchess trước, còn lại tank/đấu sĩ hàng đầu, sát thủ hàng 2, carry góc hàng cuối.
- (void)assignPositions:(NSArray<TFTMetaUnit *> *)board hints:(NSDictionary<NSString *, NSNumber *> *)hints {
    NSMutableSet *used = [NSMutableSet set];
    NSMutableArray *rest = [NSMutableArray array];
    for (TFTMetaUnit *u in board) {
        u.role = [self roleForUnit:u];
        NSNumber *h = hints[NormName(u.name)];
        if (h && ![used containsObject:h]) { u.pos = h.integerValue; [used addObject:h]; }
        else [rest addObject:u];
    }
    NSArray *front = @[@3, @2, @4, @1, @5, @0, @6, @10, @9, @11, @8, @12, @7, @13];
    NSArray *second = @[@10, @9, @11, @8, @12, @7, @13, @3, @2, @4];
    NSArray *back = @[@27, @21, @26, @22, @25, @23, @24, @20, @14, @19, @15];
    NSArray *mid = @[@24, @23, @25, @17, @16, @18, @15, @19];
    for (TFTMetaUnit *u in rest) {
        NSArray *order;
        if ([u.role isEqualToString:@"tank"] || [u.role isEqualToString:@"fighter"]) order = front;
        else if ([u.role isEqualToString:@"assassin"]) order = second;
        else if (u.items.count >= 2 || [u.role isEqualToString:@"carry"]) order = back;
        else order = mid;
        u.pos = -1;
        for (NSNumber *c in order) if (![used containsObject:c]) { u.pos = c.integerValue; [used addObject:c]; break; }
        if (u.pos < 0) for (NSInteger c = 0; c < 28; c++) if (![used containsObject:@(c)]) { u.pos = c; [used addObject:@(c)]; break; }
    }
}

- (void)positionBoards:(NSDictionary<NSNumber *, NSArray<TFTMetaUnit *> *> *)boards comp:(TFTMetaComp *)comp {
    NSDictionary *hints = [self positionHintsFor:comp];
    for (NSNumber *k in boards) [self assignPositions:boards[k] hints:hints];
}

// Ước lượng đội từng cấp từ đội cuối: cấp thấp dùng tướng rẻ, ưu tiên tướng có đồ.
- (TFTCompGuide *)fallbackGuideForComp:(TFTMetaComp *)comp {
    TFTCompGuide *g = [TFTCompGuide new];
    g.compId = comp.compId;
    g.note = TFTL(@"Ước lượng từ đội hình cuối", @"Estimated from the final board");
    NSMutableDictionary *boards = [NSMutableDictionary dictionary];
    NSArray *units = comp.units ?: @[];
    for (NSInteger L = 4; L <= 10; L++) {
        NSInteger maxCost = L <= 4 ? 2 : (L <= 6 ? 3 : (L == 7 ? 4 : 5));
        NSMutableArray *cands = [NSMutableArray array];
        for (TFTMetaUnit *u in units) if (u.cost <= maxCost) [cands addObject:u];
        [cands sortUsingComparator:^NSComparisonResult(TFTMetaUnit *a, TFTMetaUnit *b) {
            BOOL ia = a.items.count > 0, ib = b.items.count > 0;
            if (ia != ib) return ia ? NSOrderedAscending : NSOrderedDescending;
            return a.cost > b.cost ? NSOrderedAscending : (a.cost < b.cost ? NSOrderedDescending : NSOrderedSame);
        }];
        NSMutableArray *board = [NSMutableArray array];
        for (TFTMetaUnit *u in cands) { if ((NSInteger)board.count >= L) break; [board addObject:[self copyUnit:u keepItems:YES]]; }
        if ((NSInteger)board.count < L) {
            NSArray *rest = [units sortedArrayUsingComparator:^NSComparisonResult(TFTMetaUnit *a, TFTMetaUnit *b) {
                return a.cost < b.cost ? NSOrderedAscending : (a.cost > b.cost ? NSOrderedDescending : NSOrderedSame);
            }];
            for (TFTMetaUnit *u in rest) {
                if ((NSInteger)board.count >= L) break;
                BOOL dup = NO;
                for (TFTMetaUnit *x in board) if ([x.name isEqualToString:u.name]) dup = YES;
                if (!dup) [board addObject:[self copyUnit:u keepItems:YES]];
            }
        }
        [board sortUsingComparator:^NSComparisonResult(TFTMetaUnit *a, TFTMetaUnit *b) {
            return a.cost < b.cost ? NSOrderedAscending : (a.cost > b.cost ? NSOrderedDescending : NSOrderedSame);
        }];
        boards[@(L)] = board;
    }
    [self positionBoards:boards comp:comp];
    g.boards = boards;
    g.timing = @{@4: @"2-1", @5: @"2-5", @6: @"3-2", @7: @"3-5", @8: @"4-2", @9: @"5-1", @10: @"5-5"};
    int target = 8; NSString *label = @"";
    [comp rollStyle:&target label:&label];
    g.rollLevel = target;
    NSMutableArray *aug = [NSMutableArray array];
    for (NSUInteger i = 0; i < comp.augments.count; i++) {
        TFTMetaItem *a = [TFTMetaItem new];
        NSString *key = i < comp.augmentKeys.count ? comp.augmentKeys[i] : comp.augments[i];
        a.key = key; a.name = comp.augments[i]; a.tier = @""; a.desc = @"";
        a.imageURL = [NSString stringWithFormat:@"https://cdn.metatft.com/file/metatft/augments/da_%@.png", key.lowercaseString];
        [aug addObject:a];
    }
    g.augments = [self resolveAugments:aug];
    g.generalAugments = [self generalAugments];
    g.fetched = [NSDate dateWithTimeIntervalSince1970:0];
    return g;
}

// Đổi khoá lõi lolchess sang tên tiếng Việt + icon từ bảng tra MetaTFT (nếu có).
- (NSArray<TFTMetaItem *> *)resolveAugments:(NSArray<TFTMetaItem *> *)augs {
    NSArray *list = Arr(_lookup[@"augments"]);
    if (!list.count) return augs;
    NSMutableDictionary *byKey = [NSMutableDictionary dictionary];
    for (id a in list) {
        NSString *api = Str(Dict(a)[@"apiName"]);
        NSString *k = [api hasPrefix:@"DA_"] ? [api substringFromIndex:3] : api;
        byKey[k.lowercaseString] = a;
    }
    for (TFTMetaItem *it in augs) {
        NSDictionary *a = Dict(byKey[it.key.lowercaseString]);
        if (!a.count) continue;
        it.name = Str(a[@"name"]);
        it.desc = TFTFormatGameText(Str(a[@"desc"]), a);
        it.rarity = Str(a[@"rarity"]);
        it.imageURL = [NSString stringWithFormat:@"https://cdn.metatft.com/file/metatft/augments/%@.png", Str(a[@"apiName"]).lowercaseString];
    }
    return augs;
}

- (TFTMetaComp *)closestMetaTFTCompTo:(TFTMetaComp *)comp score:(double *)score {
    NSMutableSet *mine = [NSMutableSet set];
    for (TFTMetaUnit *u in comp.units) [mine addObject:NormName(u.name)];
    TFTMetaComp *best = nil;
    double bestScore = 0;
    for (TFTMetaComp *c in _metatft) {
        NSMutableSet *other = [NSMutableSet set];
        for (TFTMetaUnit *u in c.units) [other addObject:NormName(u.name)];
        NSMutableSet *inter = [mine mutableCopy]; [inter intersectSet:other];
        NSMutableSet *uni = [mine mutableCopy]; [uni unionSet:other];
        double j = uni.count ? (double)inter.count / uni.count : 0;
        if (j > bestScore) { bestScore = j; best = c; }
    }
    if (score) *score = bestScore;
    return best;
}

- (void)loadGuideForComp:(TFTMetaComp *)comp done:(void (^)(TFTCompGuide *))done {
    if (!comp) return;
    if (_lookup.count) [self fillUnlocksForComps:@[comp]];
    TFTCompGuide *cached = _guides[comp.compId];
    if (cached && -[cached.fetched timeIntervalSinceNow] < 6 * 3600) { done(cached); return; }

    // Đội tự build: giữ đúng đội của bạn (đội cuối + các cấp suy ra), mượn lịch lên cấp / roll / lõi của đội meta gần giống nhất.
    BOOL academy = [comp.source isEqualToString:@"TFT Academy"];
    if ([comp.source isEqualToString:@"custom"] || academy) {
        TFTCompGuide *mine = [self fallbackGuideForComp:comp];
        if (comp.levelBoards.count) {
            NSMutableDictionary *b = [mine.boards mutableCopy] ?: [NSMutableDictionary dictionary];
            for (NSNumber *L in comp.levelBoards) b[L] = comp.levelBoards[L];
            mine.boards = b;
        }
        NSMutableArray *picked = [NSMutableArray array];
        if (comp.augments.count) {
            NSMutableDictionary *ref = [NSMutableDictionary dictionary];
            for (id x in Arr(_lookup[@"augments"])) ref[Str(Dict(x)[@"name"])] = x;
            for (NSString *n in comp.augments) {
                NSDictionary *a = Dict(ref[n]);
                TFTMetaItem *it = [TFTMetaItem new];
                NSString *api = Str(a[@"apiName"]);
                it.key = [api hasPrefix:@"DA_"] ? [api substringFromIndex:3] : api;
                it.name = n;
                it.rarity = Str(a[@"rarity"]);
                it.desc = a.count ? TFTFormatGameText(Str(a[@"desc"]), a) : @"";
                it.tier = academy ? (_acAugTier[api] ?: @"TFT Academy") : TFTL(@"Bạn chọn", @"Your pick");
                it.imageURL = api.length ? [NSString stringWithFormat:@"https://cdn.metatft.com/file/metatft/augments/%@.png", api.lowercaseString] : @"";
                [picked addObject:it];
            }
            mine.augments = picked;
        }
        double sc = 0;
        TFTMetaComp *near = [self closestMetaTFTCompTo:comp score:&sc];
        if (!near || sc < 0.3) {
            mine.note = academy ? [@"TFT Academy · " stringByAppendingString:comp.levelling ?: @""] : TFTL(@"Đội tự build · hướng dẫn suy ra từ đội của bạn", @"Custom comp · guide derived from your board");
            dispatch_async(dispatch_get_main_queue(), ^{ done(mine); });
            return;
        }
        [self loadGuideForComp:near done:^(TFTCompGuide *g) {
            if (g.timing.count) mine.timing = g.timing;
            if (g.rollLevel) mine.rollLevel = g.rollLevel;
            if (g.augments.count) mine.augments = picked.count ? [picked arrayByAddingObjectsFromArray:g.augments] : g.augments;
            if (g.generalAugments.count) mine.generalAugments = g.generalAugments;
            mine.note = academy ? [NSString stringWithFormat:TFTL(@"TFT Academy · %@ · lịch lên cấp theo MetaTFT", @"TFT Academy · %@ · levelling from MetaTFT"), comp.levelling ?: @""]
                                : [NSString stringWithFormat:TFTL(@"Đội tự build · lịch lên cấp, roll, lõi theo đội gần giống: %@", @"Custom comp · levelling, roll and augments from closest comp: %@"), near.name];
            done(mine);
        }];
        return;
    }
    TFTMetaComp *source = comp;
    NSString *note = TFTL(@"MetaTFT · dữ liệu trận Bạch Kim+", @"MetaTFT · Platinum+ match data");
    if (![comp.source isEqualToString:@"MetaTFT"]) {
        double sc = 0;
        source = [self closestMetaTFTCompTo:comp score:&sc];
        if (!source || sc < 0.4) {
            [self loadLookupForSet:_metatftSet done:^(NSDictionary *lookup) {
                if (lookup.count) self->_lookup = lookup;
                TFTCompGuide *fb = cached ?: [self fallbackGuideForComp:comp];
                dispatch_async(dispatch_get_main_queue(), ^{ done(fb); });
            }];
            return;
        }
        note = [NSString stringWithFormat:TFTL(@"Theo cấp từ MetaTFT (đội gần giống: %@)", @"Levels from MetaTFT (closest comp: %@)"), source.name];
    }
    NSString *cluster = [source.compId stringByReplacingOccurrencesOfString:@"metatft:" withString:@""];
    NSInteger clusterSet = cluster.integerValue / 1000;
    NSString *ref = @"https://www.metatft.com/comps";
    NSString *url = [NSString stringWithFormat:@"https://api-hc.metatft.com/tft-comps-api/comp_details?comp=%@&cluster_id=%ld", cluster, (long)clusterSet];

    void (^finish)(TFTCompGuide *) = ^(TFTCompGuide *g) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (g.fetched.timeIntervalSince1970 > 0) {
                self->_guides[comp.compId] = g;
                [self saveCache];
            }
            done(g);
        });
    };

    [self loadLookupForSet:_metatftSet done:^(NSDictionary *lookup) {
        if (lookup.count) self->_lookup = lookup;
        [self getJSON:url referer:ref done:^(id json, NSString *err) {
            NSDictionary *r = Dict(Dict(json)[@"results"]);
            if (!r.count) { finish(cached ?: [self fallbackGuideForComp:comp]); return; }
            [self loadAugmentTiers:^(NSDictionary *tiers) {
                TFTCompGuide *g = [self buildGuideFrom:r comp:comp cluster:cluster tiers:tiers];
                g.note = note;
                finish(g);
            }];
        }];
    }];
}

- (void)loadAugmentTiers:(void (^)(NSDictionary *))done {
    if (_augTiers && -[_augTiersFetched timeIntervalSinceNow] < 6 * 3600) { done(_augTiers); return; }
    [self getJSON:@"https://api-hc.metatft.com/tft-stat-api/augments_tiers" referer:@"https://www.metatft.com/augments" done:^(id json, NSString *err) {
        NSArray *list = Arr(Dict(Dict(Dict(json)[@"content"])[@"content"])[@"tierList"]);
        if (list.count) self->_augGlobal = list;
    }];
    [self getJSON:@"https://api-hc.metatft.com/tft-comps-api/comp_augment_tiers" referer:@"https://www.metatft.com/comps" done:^(id json, NSString *err) {
        NSDictionary *r = Dict(Dict(json)[@"results"]);
        if (r.count) { self->_augTiers = r; self->_augTiersFetched = [NSDate date]; }
        done(self->_augTiers ?: @{});
    }];
}

- (TFTCompGuide *)buildGuideFrom:(NSDictionary *)r comp:(TFTMetaComp *)comp cluster:(NSString *)cluster tiers:(NSDictionary *)tiers {
    TFTCompGuide *fb = [self fallbackGuideForComp:comp];
    NSMutableDictionary *unitRef = [NSMutableDictionary dictionary];
    for (id u in Arr(_lookup[@"units"])) unitRef[Str(Dict(u)[@"apiName"])] = u;
    NSMutableDictionary *itemsByName = [NSMutableDictionary dictionary], *starByName = [NSMutableDictionary dictionary];
    for (TFTMetaUnit *u in comp.units) {
        if (u.items.count) itemsByName[NormName(u.name)] = u.items;
        if (u.star) starByName[NormName(u.name)] = @(u.star);
    }

    NSArray<TFTMetaUnit *> *(^board)(NSArray *, BOOL) = ^NSArray *(NSArray *apis, BOOL finalBoard) {
        NSMutableArray *out = [NSMutableArray array];
        for (NSString *api in apis) {
            NSDictionary *ref = Dict(unitRef[api]);
            TFTMetaUnit *u = [TFTMetaUnit new];
            u.key = api;
            u.name = Str(ref[@"name"]).length ? Str(ref[@"name"]) : [[api stringByReplacingOccurrencesOfString:@"DA_" withString:@""] stringByReplacingOccurrencesOfString:@"19" withString:@""];
            u.cost = [ref[@"cost"] integerValue];
            u.imageURL = [NSString stringWithFormat:@"https://cdn.metatft.com/file/metatft/champions/%@.png", api.lowercaseString];
            u.items = itemsByName[NormName(u.name)] ?: @[];
            u.star = finalBoard ? [starByName[NormName(u.name)] integerValue] : 0;
            u.unlock = UnlockText(ref);
            if (!u.unlock.length) for (TFTMetaUnit *cu in comp.units) if ([NormName(cu.name) isEqualToString:NormName(u.name)] && cu.unlock.length) u.unlock = cu.unlock;
            [out addObject:u];
        }
        [out sortUsingComparator:^NSComparisonResult(TFTMetaUnit *a, TFTMetaUnit *b) {
            return a.cost < b.cost ? NSOrderedAscending : (a.cost > b.cost ? NSOrderedDescending : NSOrderedSame);
        }];
        return out;
    };

    NSMutableDictionary *boards = [fb.boards mutableCopy];
    NSDictionary *early = Dict(r[@"early_options"]);
    for (NSString *k in early) {
        NSDictionary *best = nil;
        for (id e in Arr(early[k])) if (!best || [Dict(e)[@"count"] doubleValue] > [best[@"count"] doubleValue]) best = Dict(e);
        NSArray *apis = SplitAmp(Str(best[@"unit_list"]));
        if (apis.count) boards[@(k.integerValue)] = board(apis, NO);
    }
    NSDictionary *opts = Dict(r[@"options"]);
    for (NSString *k in opts) {
        NSInteger L = k.integerValue;
        if (L < 7 || L > 10) continue;
        if (L == 7 && early[@"7"]) continue;
        NSDictionary *best = nil;
        for (id e in Arr(opts[k])) if (!best || [Dict(e)[@"score"] doubleValue] > [best[@"score"] doubleValue]) best = Dict(e);
        NSArray *apis = SplitAmp(Str(best[@"units_list"]));
        if (apis.count) boards[@(L)] = board(apis, L >= 8);
    }

    NSMutableDictionary *timing = [fb.timing mutableCopy];
    for (id lv in Arr(r[@"levels"])) {
        NSDictionary *d = Dict(lv);
        NSString *st = Str(d[@"stage"]), *rd = Str(d[@"round"]);
        if (st.length && rd.length) timing[@([d[@"level"] integerValue])] = [NSString stringWithFormat:@"%@-%@", st, rd];
    }

    NSInteger rollLevel = fb.rollLevel;
    double bestRate = 0;
    NSDictionary *rr = Dict(r[@"rerolls"]);
    for (NSString *k in rr) {
        NSInteger L = k.integerValue;
        if (L < 4 || L > 9) continue;
        double rerolls = [Dict(rr[k])[@"rerolls"] doubleValue], matches = [Dict(rr[k])[@"matches"] doubleValue];
        double rate = matches > 0 ? rerolls / matches : 0;
        if (rate > bestRate) { bestRate = rate; rollLevel = L; }
    }

    NSMutableArray *augs = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    NSMutableDictionary *augRef = [NSMutableDictionary dictionary];
    for (id a in Arr(_lookup[@"augments"])) augRef[Str(Dict(a)[@"apiName"])] = a;
    // Lõi của lolchess (nếu đội lấy từ lolchess) đứng trước.
    for (TFTMetaItem *a in fb.augments) { [augs addObject:a]; [seen addObject:a.key.lowercaseString]; }
    for (id a in Arr(Dict(tiers[cluster])[@"augments"])) {
        NSString *api = Str(Dict(a)[@"id"]);
        NSString *k = [api hasPrefix:@"DA_"] ? [api substringFromIndex:3] : api;
        if ([seen containsObject:k.lowercaseString]) continue;
        [seen addObject:k.lowercaseString];
        NSDictionary *ref = Dict(augRef[api]);
        TFTMetaItem *it = [TFTMetaItem new];
        it.key = k;
        it.name = Str(ref[@"name"]).length ? Str(ref[@"name"]) : PrettyKey(k);
        it.desc = TFTFormatGameText(Str(ref[@"desc"]), ref);
        it.rarity = Str(ref[@"rarity"]);
        it.tier = Str(Dict(a)[@"tier"]);
        it.imageURL = [NSString stringWithFormat:@"https://cdn.metatft.com/file/metatft/augments/%@.png", api.lowercaseString];
        [augs addObject:it];
    }

    [self positionBoards:boards comp:comp];
    TFTCompGuide *g = [TFTCompGuide new];
    g.generalAugments = [self generalAugments];
    g.compId = comp.compId;
    g.boards = boards;
    g.timing = timing;
    g.rollLevel = rollLevel;
    g.augments = augs;
    g.fetched = [NSDate date];
    return g;
}


// Lõi mạnh chung theo bậc Bạc / Vàng / Kim cương: từ bảng xếp hạng lõi của MetaTFT (augments_tiers).
- (NSArray<TFTMetaItem *> *)generalAugments {
    NSMutableDictionary *ref = [NSMutableDictionary dictionary];
    for (id a in Arr(_lookup[@"augments"])) ref[Str(Dict(a)[@"apiName"])] = a;
    NSMutableDictionary<NSString *, NSNumber *> *count = [NSMutableDictionary dictionary];
    NSMutableArray *out = [NSMutableArray array];
    for (id tierObj in _augGlobal) {
        NSString *label = Str(Dict(tierObj)[@"label"]);
        for (id x in Arr(Dict(tierObj)[@"content"])) {
            NSString *api = Str(Dict(x)[@"id"]);
            NSDictionary *a = Dict(ref[api]);
            NSString *rarity = Str(a[@"rarity"]);
            if (!a.count || !rarity.length || [count[rarity] integerValue] >= 4) continue;
            count[rarity] = @([count[rarity] integerValue] + 1);
            TFTMetaItem *it = [TFTMetaItem new];
            it.key = [api hasPrefix:@"DA_"] ? [api substringFromIndex:3] : api;
            it.name = Str(a[@"name"]);
            it.desc = TFTFormatGameText(Str(a[@"desc"]), a);
            it.rarity = rarity;
            it.tier = label;
            it.imageURL = [NSString stringWithFormat:@"https://cdn.metatft.com/file/metatft/augments/%@.png", api.lowercaseString];
            [out addObject:it];
        }
    }
    return out;
}

// Gắn điều kiện mở khoá (từ bảng tra MetaTFT) cho tướng của đội lolchess.
- (void)fillUnlocksForComps:(NSArray<TFTMetaComp *> *)comps {
    NSMutableDictionary *byName = [NSMutableDictionary dictionary];
    for (id x in Arr(_lookup[@"units"])) {
        NSString *t = UnlockText(Dict(x));
        NSString *k = NormName(Str(Dict(x)[@"name"]));
        if (t.length && k.length && !byName[k]) byName[k] = t;
    }
    for (TFTMetaComp *c in comps) for (TFTMetaUnit *u in c.units) if (!u.unlock.length) u.unlock = byName[NormName(u.name)] ?: @"";
}
@end
