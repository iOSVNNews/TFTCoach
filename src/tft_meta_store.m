#import "tft_meta_store.h"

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

@interface TFTMetaComp ()
- (tft_roll_style)rollStyle:(int *)target label:(NSString *_Nonnull *_Nonnull)label;
@end

#pragma mark - Item / Unit

@implementation TFTMetaItem
- (NSDictionary *)dictionary { return @{@"k": _key ?: @"", @"n": _name ?: @"", @"i": _imageURL ?: @""}; }
+ (instancetype)itemFromDictionary:(NSDictionary *)d {
    TFTMetaItem *it = [TFTMetaItem new];
    it.key = Str(d[@"k"]); it.name = Str(d[@"n"]); it.imageURL = Str(d[@"i"]);
    return it;
}
@end

@implementation TFTMetaUnit
- (NSDictionary *)dictionary {
    NSMutableArray *items = [NSMutableArray array];
    for (TFTMetaItem *it in _items) [items addObject:[it dictionary]];
    return @{@"k": _key ?: @"", @"n": _name ?: @"", @"i": _imageURL ?: @"", @"c": @(_cost), @"s": @(_star), @"it": items};
}
+ (instancetype)unitFromDictionary:(NSDictionary *)d {
    TFTMetaUnit *u = [TFTMetaUnit new];
    u.key = Str(d[@"k"]); u.name = Str(d[@"n"]); u.imageURL = Str(d[@"i"]);
    u.cost = [d[@"c"] integerValue]; u.star = [d[@"s"] integerValue];
    NSMutableArray *items = [NSMutableArray array];
    for (id x in Arr(d[@"it"])) [items addObject:[TFTMetaItem itemFromDictionary:Dict(x)]];
    u.items = items;
    return u;
}
@end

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
    if (_avgPlace > 0) [parts addObject:[NSString stringWithFormat:@"Hạng TB %.2f", _avgPlace]];
    if (_top4Rate > 0) [parts addObject:[NSString stringWithFormat:@"Top4 %.0f%%", _top4Rate * 100]];
    if (_winRate > 0) [parts addObject:[NSString stringWithFormat:@"Top1 %.1f%%", _winRate * 100]];
    if (_cost > 0) [parts addObject:[NSString stringWithFormat:@"%ld vàng", (long)_cost]];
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
        *label = [NSString stringWithFormat:@"Reroll L%d · Slow roll >50v", slowLevel];
        return slowLevel == 5 ? TFT_ROLL_STYLE_SLOW_L5 : (slowLevel == 6 ? TFT_ROLL_STYLE_SLOW_L6 : TFT_ROLL_STYLE_SLOW_L7);
    }
    *target = 8;
    *label = [lv containsString:@"9"] ? @"Fast 9 · Roll 4-2, lên 9" : @"Fast 8 · Roll 4-2 / 4-5";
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

- (NSDictionary *)dictionary {
    NSMutableArray *units = [NSMutableArray array];
    for (TFTMetaUnit *u in _units) [units addObject:[u dictionary]];
    return @{@"id": _compId ?: @"", @"src": _source ?: @"", @"n": _name ?: @"", @"t": _tier ?: @"",
             @"lv": _levelling ?: @"", @"tag": _tag ?: @"", @"avg": @(_avgPlace), @"t4": @(_top4Rate),
             @"w": @(_winRate), @"p": @(_pickRate), @"g": @(_games), @"c": @(_cost),
             @"u": units, @"a": _augments ?: @[]};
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
    NSMutableArray *aug = [NSMutableArray array];
    for (id x in Arr(d[@"a"])) if (Str(x).length) [aug addObject:Str(x)];
    c.augments = aug;
    return c;
}
@end

#pragma mark - Store

@implementation TFTMetaStore {
    NSArray<TFTMetaComp *> *_lolchess;
    NSArray<TFTMetaComp *> *_metatft;
    NSString *_lolchessPatch;
    NSString *_metatftPatch;
    NSURLSession *_session;
    NSMutableArray *_waiters;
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
        cfg.HTTPAdditionalHeaders = @{@"User-Agent": kUA, @"Accept-Language": @"vi-VN,vi;q=0.9,en;q=0.6"};
        _session = [NSURLSession sessionWithConfiguration:cfg];
        _waiters = [NSMutableArray array];
        _lolchess = @[];
        _metatft = @[];
        _patchLabel = @"";
        _lastError = @"";
        [self loadCache];
    }
    return self;
}

- (NSArray<TFTMetaComp *> *)comps {
    return [_lolchess arrayByAddingObjectsFromArray:_metatft];
}

- (TFTMetaComp *)compWithId:(NSString *)compId {
    for (TFTMetaComp *c in self.comps) if ([c.compId isEqualToString:compId]) return c;
    return nil;
}

- (NSString *)updatedAgoText {
    if (!_lastUpdated) return @"chưa cập nhật";
    NSTimeInterval s = -[_lastUpdated timeIntervalSinceNow];
    if (s < 90) return @"vừa cập nhật";
    if (s < 3600) return [NSString stringWithFormat:@"%.0f phút trước", s / 60];
    if (s < 86400) return [NSString stringWithFormat:@"%.0f giờ trước", s / 3600];
    return [NSString stringWithFormat:@"%.0f ngày trước", s / 86400];
}

#pragma mark Cache

- (NSURL *)cacheURL {
    NSURL *docs = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    return [docs URLByAppendingPathComponent:@"meta_cache.json"];
}

- (NSURL *)lookupURLForSet:(NSString *)set {
    NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    return [caches URLByAppendingPathComponent:[NSString stringWithFormat:@"metatft_lookup_%@.json", set]];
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
    _lolchessPatch = Str(root[@"lp"]);
    _metatftPatch = Str(root[@"mp"]);
    double ts = [root[@"updated"] doubleValue];
    _lastUpdated = ts > 0 ? [NSDate dateWithTimeIntervalSince1970:ts] : nil;
    [self rebuildPatchLabel];
}

- (void)saveCache {
    NSMutableArray *l = [NSMutableArray array], *m = [NSMutableArray array];
    for (TFTMetaComp *c in _lolchess) [l addObject:[c dictionary]];
    for (TFTMetaComp *c in _metatft) [m addObject:[c dictionary]];
    NSDictionary *root = @{@"updated": @(_lastUpdated.timeIntervalSince1970), @"lp": _lolchessPatch ?: @"",
                           @"mp": _metatftPatch ?: @"", @"lolchess": l, @"metatft": m};
    NSData *data = [NSJSONSerialization dataWithJSONObject:root options:0 error:nil];
    [data writeToURL:[self cacheURL] atomically:YES];
}

- (void)rebuildPatchLabel {
    NSMutableArray *p = [NSMutableArray array];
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
    if (!_lastUpdated || -[_lastUpdated timeIntervalSinceNow] > kStaleAfter || self.comps.count == 0) {
        [self refreshWithCompletion:nil];
    }
}

- (void)refreshWithCompletion:(void (^)(BOOL, NSString *))completion {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (completion) [self->_waiters addObject:[completion copy]];
        if (self->_isRefreshing) return;
        self->_isRefreshing = YES;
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

        dispatch_group_notify(g, dispatch_get_main_queue(), ^{
            BOOL any = NO;
            if (lol.count) { self->_lolchess = lol; self->_lolchessPatch = lolPatch ?: @""; any = YES; }
            if (mt.count) { self->_metatft = mt; self->_metatftPatch = mtPatch ?: @""; any = YES; }
            NSMutableArray *errs = [NSMutableArray array];
            if (lolErr) [errs addObject:[NSString stringWithFormat:@"lolchess: %@", lolErr]];
            if (mtErr) [errs addObject:[NSString stringWithFormat:@"MetaTFT: %@", mtErr]];
            self->_lastError = [errs componentsJoinedByString:@" · "];
            if (any) {
                self->_lastUpdated = [NSDate date];
                [self rebuildPatchLabel];
                [self saveCache];
            }
            self->_isRefreshing = NO;
            NSString *msg = any
                ? [NSString stringWithFormat:@"Đã cập nhật meta: %lu đội lolchess + %lu đội MetaTFT%@",
                   (unsigned long)self->_lolchess.count, (unsigned long)self->_metatft.count,
                   errs.count ? [@" (lỗi " stringByAppendingFormat:@"%@)", self->_lastError] : @""]
                : [NSString stringWithFormat:@"Không cập nhật được meta (%@). Đang dùng dữ liệu cũ.", self->_lastError];
            NSArray *waiters = [self->_waiters copy];
            [self->_waiters removeAllObjects];
            for (void (^w)(BOOL, NSString *) in waiters) w(any, msg);
            [NSNotificationCenter.defaultCenter postNotificationName:TFTMetaStoreDidUpdateNotification object:self];
        });
    });
}

#pragma mark lolchess.gg

- (void)fetchLolchess:(void (^)(NSArray *, NSString *, NSString *))done {
    [self get:@"https://lolchess.gg/meta" referer:nil done:^(NSData *data, NSString *err) {
        if (!data) { done(nil, nil, err); return; }
        NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        NSRange tag = [html rangeOfString:@"id=\"__NEXT_DATA__\""];
        if (tag.location == NSNotFound) { done(nil, nil, @"không thấy dữ liệu trang"); return; }
        NSRange gt = [html rangeOfString:@">" options:0 range:NSMakeRange(NSMaxRange(tag), html.length - NSMaxRange(tag))];
        NSRange end = [html rangeOfString:@"</script>" options:0 range:NSMakeRange(NSMaxRange(gt), html.length - NSMaxRange(gt))];
        if (gt.location == NSNotFound || end.location == NSNotFound) { done(nil, nil, @"dữ liệu trang hỏng"); return; }
        NSString *json = [html substringWithRange:NSMakeRange(NSMaxRange(gt), end.location - NSMaxRange(gt))];
        NSDictionary *root = Dict([NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil]);
        NSArray *queries = Arr(Dict(Dict(Dict(root[@"props"])[@"pageProps"])[@"dehydratedState"])[@"queries"]);

        NSMutableDictionary *champs = [NSMutableDictionary dictionary], *items = [NSMutableDictionary dictionary];
        NSArray *decks = @[];
        NSString *patch = @"";
        for (id q in queries) {
            NSString *k = Str([Arr(Dict(q)[@"queryKey"]) firstObject]);
            NSDictionary *d = Dict(Dict(Dict(q)[@"state"])[@"data"]);
            if ([k isEqualToString:@"championRefs"]) {
                for (id c in Arr(d[@"champions"])) champs[Str(Dict(c)[@"key"])] = c;
            } else if ([k isEqualToString:@"itemRefs"]) {
                for (id i in Arr(d[@"items"])) items[Str(Dict(i)[@"key"])] = i;
            } else if ([k isEqualToString:@"getGuideDecks"]) {
                decks = Arr(d[@"guideDecks"]);
                for (id gd in Arr(d[@"guides"])) {
                    if ([Str(Dict(gd)[@"key"]) isEqualToString:@"live"]) patch = Str(Dict(gd)[@"name"]);
                }
            }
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
                NSMutableArray *its = [NSMutableArray array];
                for (id ik in Arr(slot[@"items"])) {
                    NSDictionary *ir = Dict(items[Str(ik)]);
                    TFTMetaItem *it = [TFTMetaItem new];
                    it.key = Str(ik);
                    it.name = ir.count ? Str(ir[@"name"]) : Str(ik);
                    it.imageURL = Str(ir[@"imageUrl"]);
                    [its addObject:it];
                }
                u.items = its;
                [units addObject:u];
            }
            if (units.count == 0) continue;
            c.units = units;
            NSMutableArray *aug = [NSMutableArray array];
            for (id a in Arr(Dict(deck[@"data"])[@"augments"])) [aug addObject:PrettyKey(Str(a))];
            c.augments = aug;
            int target = 8; NSString *label = @"";
            [c rollStyle:&target label:&label];
            c.levelling = [label componentsSeparatedByString:@" · "].firstObject ?: @"";
            [out addObject:c];
        }
        done(out.count ? out : nil, patch, out.count ? nil : @"không đọc được đội hình");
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
    NSString *url = [NSString stringWithFormat:@"https://data.metatft.com/lookups/%@_latest_vi_vn.json", set];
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
        if (!cd.count) { done(nil, nil, err1 ?: @"không có dữ liệu đội hình"); return; }
        NSString *set = Str(cd[@"tft_set"]);
        if (!set.length) set = @"TFTSet19";
        NSString *statsURL = @"https://api-hc.metatft.com/tft-comps-api/comps_stats?queue=1100&patch=current&days=3&rank=CHALLENGER,DIAMOND,EMERALD,GRANDMASTER,MASTER,PLATINUM&permit_filter_adjustment=true";
        [self getJSON:statsURL referer:ref done:^(id csJSON, NSString *err2) {
            NSDictionary *cs = Dict(csJSON);
            if (!cs.count) { done(nil, nil, err2 ?: @"không có số liệu"); return; }
            [self loadLookupForSet:set done:^(NSDictionary *lookup) {
                NSArray *comps = [self buildMetaTFTComps:cd stats:cs lookup:lookup];
                NSDictionary *rp = Dict(cs[@"resolved_patch"]);
                NSString *patch = Str(rp[@"patch"]);
                if (patch.length) patch = [patch stringByAppendingString:Str(rp[@"b_patch_version"])];
                done(comps.count ? comps : nil, patch, comps.count ? nil : @"không đọc được đội hình");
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
        if (!comp.name.length) comp.name = [@"Đội #" stringByAppendingString:clusterId];

        NSString *lv = Str(c[@"levelling"]);
        if ([lv hasPrefix:@"lvl "]) lv = [@"Reroll L" stringByAppendingString:[lv substringFromIndex:4]];
        else if ([lv isEqualToString:@"Standard"]) lv = @"Tiêu chuẩn · L8";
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
            NSMutableArray *its = [NSMutableArray array];
            for (id ik in Arr(buildFor[api])) {
                NSString *ia = Str(ik);
                TFTMetaItem *it = [TFTMetaItem new];
                it.key = ia;
                NSString *nm = Str(Dict(itemRef[ia])[@"name"]);
                it.name = nm.length ? nm : PrettyKey([ia stringByReplacingOccurrencesOfString:@"DA_" withString:@""]);
                it.imageURL = img(@"items", ia);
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
        if (units.count) [out addObject:comp];
    }
    [out sortUsingComparator:^NSComparisonResult(TFTMetaComp *a, TFTMetaComp *b) {
        return a.avgPlace < b.avgPlace ? NSOrderedAscending : (a.avgPlace > b.avgPlace ? NSOrderedDescending : NSOrderedSame);
    }];
    return out;
}

@end
