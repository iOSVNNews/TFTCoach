#import "tft_cloud_ai.h"
#import "tft_lang.h"
#import "tft_comp_views.h"
#import <Security/Security.h>
#import <SafariServices/SafariServices.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

NSString *const TFTAISourceChangedNotification = @"TFTAISourceChangedNotification";
NSString *const TFTLocalModelChangedNotification = @"TFTLocalModelChangedNotification";

static NSString *const kKCService = @"vn.iosvn.tftcoach.ai";

static NSString *ProvKey(TFTAIProvider p) {
    switch (p) {
        case TFTAIProviderOpenAI: return @"openai";
        case TFTAIProviderGemini: return @"gemini";
        case TFTAIProviderClaude: return @"claude";
        case TFTAIProviderGrok: return @"grok";
        case TFTAIProviderCustom: return @"custom";
        default: return @"local";
    }
}

#pragma mark Keychain

static NSMutableDictionary *KCQuery(NSString *account) {
    return [@{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
              (__bridge id)kSecAttrService: kKCService,
              (__bridge id)kSecAttrAccount: account} mutableCopy];
}

// Bản sideload ký không có quyền Keychain thì SecItemAdd thất bại: khi đó cất key (đã xáo) trong NSUserDefaults.
static NSString *Scramble(NSString *v) {
    NSData *d = [v dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableData *m = [d mutableCopy];
    uint8_t *b = m.mutableBytes;
    const char *k = "iOSVN-TFTCoach";
    for (NSUInteger i = 0; i < m.length; i++) b[i] ^= (uint8_t)k[i % 14];
    return [m base64EncodedStringWithOptions:0];
}
static NSString *Unscramble(NSString *v) {
    NSMutableData *m = [[NSData alloc] initWithBase64EncodedString:v ?: @"" options:0].mutableCopy;
    if (!m.length) return nil;
    uint8_t *b = m.mutableBytes;
    const char *k = "iOSVN-TFTCoach";
    for (NSUInteger i = 0; i < m.length; i++) b[i] ^= (uint8_t)k[i % 14];
    return [[NSString alloc] initWithData:m encoding:NSUTF8StringEncoding];
}

static NSString *KCRead(NSString *account) {
    NSMutableDictionary *q = KCQuery(account);
    q[(__bridge id)kSecReturnData] = @YES;
    q[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef out = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)q, &out) == errSecSuccess && out) {
        NSData *d = CFBridgingRelease(out);
        NSString *v = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
        if (v.length) return v;
    }
    return Unscramble([NSUserDefaults.standardUserDefaults stringForKey:[@"aiK_" stringByAppendingString:account]]);
}

static void KCWrite(NSString *account, NSString *value) {
    NSMutableDictionary *q = KCQuery(account);
    SecItemDelete((__bridge CFDictionaryRef)q);
    NSString *dk = [@"aiK_" stringByAppendingString:account];
    [NSUserDefaults.standardUserDefaults removeObjectForKey:dk];
    if (!value.length) return;
    q[(__bridge id)kSecValueData] = [value dataUsingEncoding:NSUTF8StringEncoding];
    q[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    if (SecItemAdd((__bridge CFDictionaryRef)q, NULL) != errSecSuccess)
        [NSUserDefaults.standardUserDefaults setObject:Scramble(value) forKey:dk];
}

#pragma mark Model ranking

// Lấy số phiên bản trong tên model: "gpt-5.2" → 5.2, "claude-opus-4-5-2025…" → 4.5, "gemini-2.5-pro" → 2.5.
static double ModelVersion(NSString *name) {
    NSString *n = name.lowercaseString;
    NSRegularExpression *date = [NSRegularExpression regularExpressionWithPattern:@"\\d{4}-?\\d{2}-?\\d{2}" options:0 error:nil];
    n = [date stringByReplacingMatchesInString:n options:0 range:NSMakeRange(0, n.length) withTemplate:@""];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"(\\d+)(?:[.-](\\d{1,2})(?!\\d))?" options:0 error:nil];
    NSTextCheckingResult *m = [re firstMatchInString:n options:0 range:NSMakeRange(0, n.length)];
    if (!m) return 0;
    double major = [[n substringWithRange:[m rangeAtIndex:1]] doubleValue];
    if (major > 50) return 0;
    double minor = 0;
    if ([m rangeAtIndex:2].location != NSNotFound) {
        NSString *mi = [n substringWithRange:[m rangeAtIndex:2]];
        minor = mi.doubleValue / pow(10, mi.length);
    }
    return major + minor;
}

static BOOL Has(NSString *s, NSString *k) { return [s rangeOfString:k].location != NSNotFound; }

static BOOL ModelUsable(TFTAIProvider p, NSString *n) {
    n = n.lowercaseString;
    NSArray *bad = @[@"embed", @"tts", @"whisper", @"dall-e", @"image", @"audio", @"realtime", @"transcribe", @"moderation",
                     @"search", @"computer-use", @"codex", @"aqa", @"imagen", @"veo", @"gemma", @"learnlm", @"live",
                     @"robotics", @"banana", @"babbage", @"davinci", @"instruct", @"deep-research", @"vision", @"oss", @"sora"];
    for (NSString *b in bad) if (Has(n, b)) return NO;
    if (p == TFTAIProviderOpenAI) {
        if (!(Has(n, @"gpt") || [n hasPrefix:@"o1"] || [n hasPrefix:@"o3"] || [n hasPrefix:@"o4"])) return NO;
        if (Has(n, @"-pro") || Has(n, @"gpt-3.5")) return NO;   // bản pro không dùng được qua chat
    }
    if (p == TFTAIProviderGemini && !Has(n, @"gemini")) return NO;
    if (p == TFTAIProviderClaude && !Has(n, @"claude")) return NO;
    if (p == TFTAIProviderGrok && (!Has(n, @"grok") || Has(n, @"code"))) return NO;
    return YES;
}

static double ModelScore(TFTAIProvider p, NSString *name) {
    NSString *n = name.lowercaseString;
    double s = ModelVersion(n) * 10;
    if (p == TFTAIProviderClaude) s += Has(n, @"opus") ? 3 : Has(n, @"sonnet") ? 2 : 0;
    else if (p == TFTAIProviderGemini) s += Has(n, @"ultra") ? 4 : Has(n, @"pro") ? 3 : Has(n, @"flash-lite") ? 0 : Has(n, @"flash") ? 1 : 0.5;
    else {
        s += Has(n, @"astra") ? 4 : Has(n, @"nano") ? -1 : Has(n, @"mini") ? 0 : Has(n, @"fast") ? 1 : 2;
        if ([n hasPrefix:@"chatgpt"]) s -= 0.5;
    }
    if (Has(n, @"preview") || Has(n, @"exp") || Has(n, @"beta")) s -= 0.3;
    if ([[NSRegularExpression regularExpressionWithPattern:@"\\d{4}-?\\d{2}-?\\d{2}|-\\d{3,4}$" options:0 error:nil]
         firstMatchInString:n options:0 range:NSMakeRange(0, n.length)]) s -= 0.05;   // ưu tiên tên gọn hơn bản chụp theo ngày
    if (Has(n, @"latest")) s += 0.02;
    return s;
}

static NSArray *RankModels(TFTAIProvider p, NSArray *names) {
    NSMutableOrderedSet *set = [NSMutableOrderedSet orderedSet];
    for (NSString *n in names) if ([n isKindOfClass:NSString.class] && ModelUsable(p, n)) [set addObject:n];
    return [set.array sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        double sa = ModelScore(p, a), sb = ModelScore(p, b);
        if (sa != sb) return sa > sb ? NSOrderedAscending : NSOrderedDescending;
        return [a compare:b];
    }];
}

#pragma mark HTTP

static NSURLSession *Session(void) {
    static NSURLSession *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *c = [NSURLSessionConfiguration defaultSessionConfiguration];
        c.timeoutIntervalForRequest = 60;
        c.timeoutIntervalForResource = 90;
        s = [NSURLSession sessionWithConfiguration:c];
    });
    return s;
}

static void SendJSONT(NSString *method, NSString *url, NSDictionary *headers, NSDictionary *body, NSTimeInterval timeout,
                      void (^done)(NSInteger status, id json, NSString *err));
static void SendJSON(NSString *method, NSString *url, NSDictionary *headers, NSDictionary *body,
                     void (^done)(NSInteger status, id json, NSString *err)) {
    SendJSONT(method, url, headers, body, 60, done);
}
static void SendJSONT(NSString *method, NSString *url, NSDictionary *headers, NSDictionary *body, NSTimeInterval timeout,
                      void (^done)(NSInteger status, id json, NSString *err)) {
    NSURL *u = [NSURL URLWithString:url];
    if (!u.host.length) { dispatch_async(dispatch_get_main_queue(), ^{ done(0, nil, TFTL(@"Địa chỉ không hợp lệ.", @"Invalid URL.")); }); return; }
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:u];
    r.timeoutInterval = timeout;
    r.HTTPMethod = method;
    [headers enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSString *v, BOOL *stop) { [r setValue:v forHTTPHeaderField:k]; }];
    if (body) {
        [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        r.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    }
    [[Session() dataTaskWithRequest:r completionHandler:^(NSData *data, NSURLResponse *resp, NSError *error) {
        NSInteger status = [(NSHTTPURLResponse *)resp statusCode];
        id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSString *err = nil;
        if (error) err = error.localizedDescription;
        else if (status < 200 || status >= 300) {
            id e = [json isKindOfClass:NSDictionary.class] ? json[@"error"] : nil;
            if ([e isKindOfClass:NSDictionary.class]) err = e[@"message"];
            else if ([e isKindOfClass:NSString.class]) err = e;
            if (!err.length) err = data.length ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : @"";
            if (err.length > 220) err = [err substringToIndex:220];
            err = [NSString stringWithFormat:@"HTTP %ld: %@", (long)status, err];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(status, json, err); });
    }] resume];
}

static NSString *OpenAIBase(TFTAIProvider p) {
    if (p == TFTAIProviderCustom) {
        NSString *b = [TFTCloudAI customBaseURL];
        while ([b hasSuffix:@"/"]) b = [b substringToIndex:b.length - 1];
        if ([b hasSuffix:@"/chat/completions"]) b = [b substringToIndex:b.length - 17];
        return b;
    }
    return p == TFTAIProviderGrok ? @"https://api.x.ai/v1" : @"https://api.openai.com/v1";
}

static NSString *Enc(NSString *s) {
    return [s stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet] ?: s;
}

static void ProbeModels(TFTAIProvider p, NSString *key, NSArray *models, void (^done)(NSArray *usable, NSString *lastErr));
NSString *const TFTAIProbeProgressNotification = @"TFTAIProbeProgressNotification";

@implementation TFTCloudAI

+ (TFTAIProvider)provider {
    NSInteger p = [NSUserDefaults.standardUserDefaults integerForKey:@"aiProvider"];
    return (p >= 0 && p <= 5) ? (TFTAIProvider)p : TFTAIProviderLocal;
}

+ (void)setProvider:(TFTAIProvider)p {
    [NSUserDefaults.standardUserDefaults setInteger:p forKey:@"aiProvider"];
    [NSNotificationCenter.defaultCenter postNotificationName:TFTAISourceChangedNotification object:nil];
}

+ (NSString *)nameFor:(TFTAIProvider)p {
    switch (p) {
        case TFTAIProviderOpenAI: return @"ChatGPT (OpenAI)";
        case TFTAIProviderGemini: return @"Gemini (Google)";
        case TFTAIProviderClaude: return @"Claude (Anthropic)";
        case TFTAIProviderGrok: return @"Grok (xAI)";
        case TFTAIProviderCustom: return TFTL(@"Tuỳ chỉnh (máy chủ riêng)", @"Custom (own server)");
        default: return TFTL(@"AI có sẵn trong máy", @"Built-in AI");
    }
}

+ (NSString *)keyFor:(TFTAIProvider)p { return p == TFTAIProviderLocal ? nil : KCRead(ProvKey(p)); }
+ (void)setKey:(NSString *)key for:(TFTAIProvider)p { KCWrite(ProvKey(p), [key stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]); }

+ (NSString *)modelFor:(TFTAIProvider)p {
    return [NSUserDefaults.standardUserDefaults stringForKey:[@"aiModel_" stringByAppendingString:ProvKey(p)]];
}

+ (void)setModel:(NSString *)model for:(TFTAIProvider)p {
    [NSUserDefaults.standardUserDefaults setObject:model forKey:[@"aiModel_" stringByAppendingString:ProvKey(p)]];
    [NSNotificationCenter.defaultCenter postNotificationName:TFTAISourceChangedNotification object:nil];
}

+ (NSArray<NSString *> *)rankedModelsFor:(TFTAIProvider)p {
    NSArray *a = [NSUserDefaults.standardUserDefaults arrayForKey:[@"aiModels_" stringByAppendingString:ProvKey(p)]];
    return a ?: @[];
}

+ (NSString *)fastestModelFor:(TFTAIProvider)p {
    NSArray *ranked = [self rankedModelsFor:p];
    for (NSString *m in ranked) {
        NSString *l = m.lowercaseString;
        if (Has(l, @"lite") || Has(l, @"nano")) continue;
        if (Has(l, @"flash") || Has(l, @"mini") || Has(l, @"haiku") || Has(l, @"fast") || Has(l, @"turbo")) return m;
    }
    return ranked.firstObject;
}

+ (NSString *)customBaseURL { return [NSUserDefaults.standardUserDefaults stringForKey:@"aiCustomBase"] ?: @""; }
+ (void)setCustomBaseURL:(NSString *)url {
    [NSUserDefaults.standardUserDefaults setObject:[url stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"" forKey:@"aiCustomBase"];
}

+ (BOOL)active {
    TFTAIProvider p = [self provider];
    if (p == TFTAIProviderCustom) return [self customBaseURL].length > 0 && [self modelFor:p].length > 0;
    return p != TFTAIProviderLocal && [self keyFor:p].length > 0;
}

+ (NSString *)summary {
    TFTAIProvider p = [self provider];
    if (p == TFTAIProviderLocal) return [self nameFor:p];
    NSString *name = [[self nameFor:p] componentsSeparatedByString:@" ("].firstObject;
    if (p == TFTAIProviderCustom && ![self customBaseURL].length) return [NSString stringWithFormat:TFTL(@"%@ · chưa có địa chỉ máy chủ", @"%@ · no server URL"), name];
    if (p != TFTAIProviderCustom && ![self keyFor:p].length) return [NSString stringWithFormat:TFTL(@"%@ · chưa có API key", @"%@ · no API key"), name];
    NSString *m = [self modelFor:p];
    if (!m.length) return name;
    BOOL maxThink = ![NSUserDefaults.standardUserDefaults boolForKey:[@"aiFast_" stringByAppendingString:ProvKey(p)]]
        && [NSUserDefaults.standardUserDefaults boolForKey:[@"aiMaxThink_" stringByAppendingString:ProvKey(p)]];
    return maxThink ? [NSString stringWithFormat:@"%@ · %@ (Max)", name, m] : [NSString stringWithFormat:@"%@ · %@", name, m];
}

+ (void)fetchModelsFor:(TFTAIProvider)p key:(NSString *)key completion:(void (^)(NSArray<NSString *> *, NSString *))done {
    key = [key stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    if (!key.length && p != TFTAIProviderCustom) { done(nil, TFTL(@"Chưa nhập API key.", @"Enter an API key first.")); return; }
    if (p == TFTAIProviderCustom && ![self customBaseURL].length) { done(nil, TFTL(@"Chưa nhập địa chỉ máy chủ.", @"Enter the server URL first.")); return; }
    NSString *url; NSDictionary *h;
    switch (p) {
        case TFTAIProviderGemini:
            url = [NSString stringWithFormat:@"https://generativelanguage.googleapis.com/v1beta/models?pageSize=1000&key=%@", Enc(key)];
            h = @{}; break;
        case TFTAIProviderClaude:
            url = @"https://api.anthropic.com/v1/models?limit=1000";
            h = @{@"x-api-key": key, @"anthropic-version": @"2023-06-01"}; break;
        case TFTAIProviderOpenAI:
        case TFTAIProviderGrok:
        case TFTAIProviderCustom:
            url = [OpenAIBase(p) stringByAppendingString:@"/models"];
            h = key.length ? @{@"Authorization": [@"Bearer " stringByAppendingString:key]} : @{}; break;
        default: done(@[], nil); return;
    }
    SendJSONT(@"GET", url, h, nil, 20, ^(NSInteger status, id json, NSString *err) {
        if (err) {
            if (status == 401 || status == 403 || status == 400) err = [TFTL(@"Key không đúng hoặc chưa được bật. ", @"Key is wrong or not enabled. ") stringByAppendingString:err];
            done(nil, err); return;
        }
        NSMutableArray *names = [NSMutableArray array];
        NSArray *list = [json isKindOfClass:NSDictionary.class] ? (json[@"data"] ?: json[@"models"]) : nil;
        for (NSDictionary *m in list) {
            if (![m isKindOfClass:NSDictionary.class]) continue;
            if (p == TFTAIProviderGemini) {
                NSArray *meth = m[@"supportedGenerationMethods"];
                if ([meth isKindOfClass:NSArray.class] && ![meth containsObject:@"generateContent"]) continue;
                NSString *n = m[@"name"];
                if ([n hasPrefix:@"models/"]) n = [n substringFromIndex:7];
                if (n) [names addObject:n];
            } else if (m[@"id"]) [names addObject:m[@"id"]];
        }
        NSArray *all = RankModels(p, names);
        if (!all.count) { done(nil, TFTL(@"Tài khoản này chưa có model chat nào dùng được.", @"This account has no usable chat model.")); return; }
        // Thử nhanh từng model (vài token): chỉ giữ model tài khoản / API này dùng được thật.
        ProbeModels(p, key, [all subarrayWithRange:NSMakeRange(0, MIN(all.count, 14))], ^(NSArray *ranked, NSString *lastErr) {
            if (!ranked.count) {
                done(nil, [TFTL(@"Key đúng nhưng chưa dùng được model nào (hết hạn mức, chưa nạp tiền hoặc chưa được cấp quyền). ", @"Key works but no model is usable (no quota/credit or no access). ") stringByAppendingString:lastErr ?: @""]);
                return;
            }
            [TFTCloudAI setKey:key for:p];
            [NSUserDefaults.standardUserDefaults setObject:ranked forKey:[@"aiModels_" stringByAppendingString:ProvKey(p)]];
            // Mặc định: model cao nhất dùng được. Giữ lựa chọn tay nếu model đó vẫn dùng được.
            NSString *cur = [TFTCloudAI modelFor:p];
            BOOL manual = [NSUserDefaults.standardUserDefaults boolForKey:[@"aiModelManual_" stringByAppendingString:ProvKey(p)]];
            if (!(manual && cur && [ranked containsObject:cur])) {
                BOOL fast = [NSUserDefaults.standardUserDefaults boolForKey:[@"aiFast_" stringByAppendingString:ProvKey(p)]];
                [NSUserDefaults.standardUserDefaults setBool:NO forKey:[@"aiModelManual_" stringByAppendingString:ProvKey(p)]];
                [TFTCloudAI setModel:fast ? [TFTCloudAI fastestModelFor:p] : ranked.firstObject for:p];
            }
            done(ranked, nil);
        });
    });
}

// Lỗi cho thấy tài khoản không dùng được model này (khác lỗi tạm thời như mạng chập chờn).
static BOOL ModelUnavailable(NSInteger status, NSString *err) {
    NSString *e = err.lowercaseString ?: @"";
    if (status == 401 || status == 403 || status == 404) return YES;
    if (status == 400) return Has(e, @"model") || Has(e, @"not supported") || Has(e, @"does not exist") || Has(e, @"not found") || Has(e, @"access");
    if (status == 402) return YES;   // hết tiền
    if (status == 429) return Has(e, @"limit: 0") || Has(e, @"insufficient_quota") || Has(e, @"free_tier") || Has(e, @"exceeded your current quota") || Has(e, @"credit");
    return NO;
}

static void ProbeModels(TFTAIProvider p, NSString *key, NSArray *models, void (^done)(NSArray *usable, NSString *lastErr)) {
    dispatch_group_t g = dispatch_group_create();
    NSMutableDictionary *ok = [NSMutableDictionary dictionary];
    __block NSString *lastErr = nil;
    for (NSString *model in models) {
        NSString *url; NSDictionary *h; NSDictionary *body;
        if (p == TFTAIProviderGemini) {
            url = [NSString stringWithFormat:@"https://generativelanguage.googleapis.com/v1beta/models/%@:generateContent?key=%@", model, Enc(key)];
            h = @{};
            body = @{@"contents": @[@{@"role": @"user", @"parts": @[@{@"text": @"hi"}]}], @"generationConfig": @{@"maxOutputTokens": @16}};
        } else if (p == TFTAIProviderClaude) {
            url = @"https://api.anthropic.com/v1/messages";
            h = @{@"x-api-key": key, @"anthropic-version": @"2023-06-01"};
            body = @{@"model": model, @"max_tokens": @1, @"messages": @[@{@"role": @"user", @"content": @"hi"}]};
        } else {
            url = [OpenAIBase(p) stringByAppendingString:@"/chat/completions"];
            h = key.length ? @{@"Authorization": [@"Bearer " stringByAppendingString:key]} : @{};
            body = p == TFTAIProviderOpenAI ? @{@"model": model, @"max_completion_tokens": @64, @"messages": @[@{@"role": @"user", @"content": @"hi"}]}
                                            : @{@"model": model, @"max_tokens": @16, @"messages": @[@{@"role": @"user", @"content": @"hi"}]};
        }
        dispatch_group_enter(g);
        SendJSONT(@"POST", url, h, body, 15, ^(NSInteger status, id json, NSString *err) {
            if (!err || !ModelUnavailable(status, err)) ok[model] = @YES;   // lỗi tạm thời: vẫn giữ
            else lastErr = err;
            [NSNotificationCenter.defaultCenter postNotificationName:TFTAIProbeProgressNotification object:nil
                                                            userInfo:@{@"total": @(models.count), @"ok": @(ok.count)}];
            dispatch_group_leave(g);
        });
    }
    dispatch_group_notify(g, dispatch_get_main_queue(), ^{
        NSMutableArray *usable = [NSMutableArray array];
        for (NSString *m in models) if (ok[m]) [usable addObject:m];
        done(usable, lastErr);
    });
}

// Model vừa báo không dùng được: bỏ khỏi danh sách đã lưu.
static void ForgetModel(TFTAIProvider p, NSString *model) {
    NSMutableArray *a = [[TFTCloudAI rankedModelsFor:p] mutableCopy];
    [a removeObject:model];
    [NSUserDefaults.standardUserDefaults setObject:a forKey:[@"aiModels_" stringByAppendingString:ProvKey(p)]];
}

static NSString *TextFromResponse(TFTAIProvider p, id json) {
    if (![json isKindOfClass:NSDictionary.class]) return nil;
    NSMutableString *out = [NSMutableString string];
    if (p == TFTAIProviderGemini) {
        for (NSDictionary *c in json[@"candidates"]) {
            for (NSDictionary *part in c[@"content"][@"parts"]) {
                if ([part[@"thought"] boolValue]) continue;
                if ([part[@"text"] isKindOfClass:NSString.class]) [out appendString:part[@"text"]];
            }
            break;
        }
    } else if (p == TFTAIProviderClaude) {
        for (NSDictionary *b in json[@"content"])
            if ([b[@"type"] isEqual:@"text"] && [b[@"text"] isKindOfClass:NSString.class]) [out appendString:b[@"text"]];
    } else {
        id c = [json[@"choices"] firstObject][@"message"][@"content"];
        if ([c isKindOfClass:NSString.class]) [out appendString:c];
        else if ([c isKindOfClass:NSArray.class])
            for (NSDictionary *b in c) if ([b[@"text"] isKindOfClass:NSString.class]) [out appendString:b[@"text"]];
    }
    return out.length ? out : nil;
}

// Lỗi cho thấy model này không dùng được (thử model kế tiếp).
static BOOL ModelError(NSInteger status, NSString *err) {
    if (status == 404) return YES;
    if (status != 400 && status != 403) return NO;
    NSString *e = err.lowercaseString;
    return Has(e, @"model") || Has(e, @"not supported") || Has(e, @"does not exist") || Has(e, @"not found") || Has(e, @"access");
}

static NSInteger gBigOut = 0;   // >0: lời đáp dài (dịch hàng loạt), dùng thay giới hạn ngắn của HUD
static void Attempt(TFTAIProvider p, NSString *key, NSArray *models, NSUInteger idx, BOOL extras, BOOL maxThink,
                    NSString *system, NSString *prompt, void (^done)(NSString *, NSString *)) {
    NSString *model = models[idx];
    NSString *url; NSDictionary *h; NSMutableDictionary *body;
    NSTimeInterval timeout = (maxThink && gBigOut == 0) ? 120 : 60;
    if (p == TFTAIProviderGemini) {
        url = [NSString stringWithFormat:@"https://generativelanguage.googleapis.com/v1beta/models/%@:generateContent?key=%@", model, Enc(key)];
        h = @{};
        NSMutableDictionary *gc = [@{@"maxOutputTokens": @(gBigOut > 0 ? gBigOut + 1024 : (maxThink ? 4096 : 2048)), @"temperature": @0.3} mutableCopy];
        NSString *lm = model.lowercaseString;
        if (extras) {
            if (maxThink) {
                if (Has(lm, @"gemini-3")) gc[@"thinkingConfig"] = @{@"thinkingLevel": @"high"};
                else if (Has(lm, @"2.5")) gc[@"thinkingConfig"] = @{@"thinkingBudget": @8192};
            } else {   // nghĩ ít để trả lời nhanh trên HUD
                if (Has(lm, @"gemini-3")) gc[@"thinkingConfig"] = @{@"thinkingLevel": @"low"};
                else if (Has(lm, @"2.5-pro")) gc[@"thinkingConfig"] = @{@"thinkingBudget": @128};
                else if (Has(lm, @"2.5")) gc[@"thinkingConfig"] = @{@"thinkingBudget": @0};
            }
        }
        body = [@{@"systemInstruction": @{@"parts": @[@{@"text": system}]},
                  @"contents": @[@{@"role": @"user", @"parts": @[@{@"text": prompt}]}],
                  @"generationConfig": gc} mutableCopy];
    } else if (p == TFTAIProviderClaude) {
        url = @"https://api.anthropic.com/v1/messages";
        h = @{@"x-api-key": key, @"anthropic-version": @"2023-06-01"};
        body = [@{@"model": model, @"max_tokens": @(gBigOut > 0 ? gBigOut : (maxThink ? 2048 : 500)), @"system": system,
                  @"messages": @[@{@"role": @"user", @"content": prompt}]} mutableCopy];
    } else {
        url = [OpenAIBase(p) stringByAppendingString:@"/chat/completions"];
        h = key.length ? @{@"Authorization": [@"Bearer " stringByAppendingString:key]} : @{};
        body = [@{@"model": model,
                  @"messages": @[@{@"role": @"system", @"content": system}, @{@"role": @"user", @"content": prompt}]} mutableCopy];
        NSString *m = model.lowercaseString;
        BOOL isAstraOrGpt6 = Has(m, @"astra") || [m hasPrefix:@"gpt-6"];
        if (p == TFTAIProviderOpenAI || isAstraOrGpt6) {
            body[@"max_completion_tokens"] = @(gBigOut > 0 ? gBigOut + 1500 : (maxThink ? 4096 : 1500));
            if (extras) {
                if (maxThink) {
                    if (isAstraOrGpt6) body[@"reasoning_effort"] = @"max";
                    else if ([m hasPrefix:@"gpt-5"] || [m hasPrefix:@"o1"] || [m hasPrefix:@"o3"] || [m hasPrefix:@"o4"]) body[@"reasoning_effort"] = @"high";
                } else {
                    // Model suy luận: nghĩ ít nhất có thể để trả lời nhanh trên HUD.
                    if (isAstraOrGpt6) body[@"reasoning_effort"] = @"low";
                    else if ([m hasPrefix:@"gpt-5."]) body[@"reasoning_effort"] = @"none";      // GPT-5.1 trở lên
                    else if ([m hasPrefix:@"gpt-5"]) body[@"reasoning_effort"] = @"minimal";
                    else if ([m hasPrefix:@"o1"] || [m hasPrefix:@"o3"] || [m hasPrefix:@"o4"]) body[@"reasoning_effort"] = @"low";
                }
            }
        } else {
            body[@"max_tokens"] = @(gBigOut > 0 ? gBigOut : (maxThink ? 2048 : 700));
            if (extras && p == TFTAIProviderGrok && Has(m, @"mini")) body[@"reasoning_effort"] = maxThink ? @"high" : @"low";
        }
    }
    SendJSONT(@"POST", url, h, body, timeout, ^(NSInteger status, id json, NSString *err) {
        if (!err) {
            NSString *t = TextFromResponse(p, json);
            if (t.length) { done(t, nil); return; }
            err = TFTL(@"AI trả về rỗng.", @"Empty answer.");
        }
        if (extras && status == 400 && (Has(err.lowercaseString, @"reasoning") || Has(err.lowercaseString, @"unsupported") || Has(err.lowercaseString, @"thinking"))) {
            Attempt(p, key, models, idx, NO, NO, system, prompt, done); return;
        }
        if (ModelUnavailable(status, err)) ForgetModel(p, model);
        if (ModelError(status, err) && idx + 1 < models.count && idx < 4) {
            Attempt(p, key, models, idx + 1, YES, maxThink, system, prompt, done); return;
        }
        if (idx > 0 && !ModelError(status, err)) [TFTCloudAI setModel:model for:p];
        done(nil, err);
    });
}

+ (void)generateLongSystem:(NSString *)system prompt:(NSString *)prompt maxTokens:(NSInteger)maxTokens completion:(void (^)(NSString *, NSString *))done {
    TFTAIProvider p = [self provider];
    NSString *key = [self keyFor:p] ?: @"";
    if (![self active]) { done(nil, @"no AI"); return; }
    // Dịch hàng loạt: dùng model nhanh, lời đáp dài.
    NSMutableArray *models = [NSMutableArray array];
    NSString *fast = [self fastestModelFor:p] ?: [self modelFor:p];
    if (fast.length) [models addObject:fast];
    NSString *cur = [self modelFor:p];
    if (cur.length && ![models containsObject:cur]) [models addObject:cur];
    if (!models.count) { done(nil, @"no model"); return; }
    gBigOut = maxTokens;
    Attempt(p, key, models, 0, YES, NO, system, prompt, ^(NSString *text, NSString *err) { gBigOut = 0; done(text, err); });
    gBigOut = 0;   // Attempt đã dựng xong yêu cầu đầu; lần thử lại dùng mặc định
}

+ (void)generateSystem:(NSString *)system prompt:(NSString *)prompt completion:(void (^)(NSString *, NSString *))done {
    TFTAIProvider p = [self provider];
    NSString *key = [self keyFor:p];
    if (p == TFTAIProviderLocal || (!key.length && p != TFTAIProviderCustom) || ![self active]) { done(nil, TFTL(@"Chưa cài nguồn AI. Vào “Nguồn AI” để nhập.", @"AI source not set up. Open “AI source”.")); return; }
    key = key ?: @"";
    BOOL fast = [NSUserDefaults.standardUserDefaults boolForKey:[@"aiFast_" stringByAppendingString:ProvKey(p)]];
    BOOL maxThink = !fast && [NSUserDefaults.standardUserDefaults boolForKey:[@"aiMaxThink_" stringByAppendingString:ProvKey(p)]];
    NSString *model = [self modelFor:p];
    NSMutableArray *models = [NSMutableArray array];
    if (model.length) [models addObject:model];
    for (NSString *m in [self rankedModelsFor:p]) if (![models containsObject:m]) [models addObject:m];
    if (!models.count) {
        [self fetchModelsFor:p key:key completion:^(NSArray *ranked, NSString *error) {
            if (!ranked.count) { done(nil, error); return; }
            Attempt(p, key, ranked, 0, YES, maxThink, system, prompt, done);
        }];
        return;
    }
    Attempt(p, key, models, 0, YES, maxThink, system, prompt, ^(NSString *text, NSString *err) {
        // Model dự phòng chạy được: nhớ lại để lần sau dùng luôn.
        done(text, err);
    });
}

@end

#pragma mark - Màn hình chọn nguồn AI

static UIFont *F(CGFloat s, UIFontWeight w) { return TFTRoundedFont(s, w); }

// Biểu tượng vẽ riêng cho từng nguồn: ô màu chuyển sắc + chữ viết tắt (không dùng icon hệ thống / logo hãng).
static UIImage *ProvIcon(TFTAIProvider p) {
    NSArray *txt = @[@"AI", @"GPT", @"G", @"C", @"X", @"+"];
    NSArray *c1 = @[[UIColor colorWithRed:0.45 green:0.32 blue:0.98 alpha:1], [UIColor colorWithRed:0.10 green:0.70 blue:0.52 alpha:1],
                    [UIColor colorWithRed:0.25 green:0.52 blue:1.00 alpha:1], [UIColor colorWithRed:0.93 green:0.52 blue:0.30 alpha:1],
                    [UIColor colorWithWhite:0.30 alpha:1], [UIColor colorWithRed:0.10 green:0.70 blue:0.78 alpha:1]];
    UIColor *c = c1[p];
    CGFloat S = 40;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(S, S)];
    UIImage *img = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGRect rect = CGRectMake(0, 0, S, S);
        [[UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:S * 0.28] addClip];
        CGFloat h, sa, br, al;
        [c getHue:&h saturation:&sa brightness:&br alpha:&al];
        NSArray *cols = @[(id)[UIColor colorWithHue:h saturation:sa * 0.85 brightness:MIN(1, br + 0.15) alpha:1].CGColor,
                          (id)[UIColor colorWithHue:h saturation:sa brightness:br * 0.8 alpha:1].CGColor];
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGGradientRef g = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)cols, NULL);
        CGContextDrawLinearGradient(ctx.CGContext, g, CGPointMake(0, 0), CGPointMake(S * 0.4, S), 0);
        CGGradientRelease(g); CGColorSpaceRelease(cs);
        [[UIColor colorWithWhite:1 alpha:0.15] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(-S * 0.3, -S * 0.75, S * 1.6, S * 1.15)] fill];
        NSString *t = txt[p];
        CGFloat fs = t.length >= 3 ? 13 : (t.length == 2 ? 16 : 20);
        NSDictionary *at = @{NSFontAttributeName: [UIFont systemFontOfSize:fs weight:UIFontWeightHeavy], NSForegroundColorAttributeName: UIColor.whiteColor};
        CGSize ts = [t sizeWithAttributes:at];
        [t drawAtPoint:CGPointMake((S - ts.width) / 2, (S - ts.height) / 2) withAttributes:at];
    }];
    return [img imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

static NSString *ProvShort(TFTAIProvider p) {
    NSArray *n = @[TFTL(@"AI trong máy", @"On-device AI"), @"ChatGPT", @"Gemini", @"Claude", @"Grok", TFTL(@"AI khác", @"Other AI")];
    return n[p];
}

static BOOL Configured(TFTAIProvider p) {
    if (p == TFTAIProviderLocal) return YES;
    if (p == TFTAIProviderCustom) return [TFTCloudAI customBaseURL].length && [TFTCloudAI modelFor:p].length;
    return [TFTCloudAI keyFor:p].length > 0 && [TFTCloudAI modelFor:p].length > 0;
}

// Ô có ô nhập chữ.
@interface TFTFieldCell : UITableViewCell
@property (nonatomic, strong) UITextField *field;
@end
@implementation TFTFieldCell
- (instancetype)initWithPlaceholder:(NSString *)ph secure:(BOOL)secure {
    if ((self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _field = [UITextField new];
        _field.translatesAutoresizingMaskIntoConstraints = NO;
        _field.font = F(18, UIFontWeightRegular);
        _field.placeholder = ph;
        _field.secureTextEntry = secure;
        _field.autocorrectionType = UITextAutocorrectionTypeNo;
        _field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        _field.clearButtonMode = UITextFieldViewModeWhileEditing;
        _field.returnKeyType = UIReturnKeyDone;
        [self.contentView addSubview:_field];
        [NSLayoutConstraint activateConstraints:@[
            [_field.leadingAnchor constraintEqualToAnchor:self.contentView.layoutMarginsGuide.leadingAnchor],
            [_field.trailingAnchor constraintEqualToAnchor:self.contentView.layoutMarginsGuide.trailingAnchor],
            [_field.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:6],
            [_field.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-6],
            [_field.heightAnchor constraintGreaterThanOrEqualToConstant:44],
        ]];
    }
    return self;
}
@end

static BOOL LooksLikeKey(TFTAIProvider p, NSString *s);

@interface TFTLocalModelsViewController : UITableViewController <UIDocumentPickerDelegate>
@end

@interface TFTAIProviderDetailViewController : UITableViewController <UITextFieldDelegate, SFSafariViewControllerDelegate>
- (instancetype)initWithProvider:(TFTAIProvider)p;
@end

#pragma mark Danh sách nguồn

@implementation TFTAISourceViewController

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = TFTL(@"Nguồn AI", @"AI source");
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:TFTBadgeIcon(@"checkmark", [UIColor colorWithRed:0.2 green:0.75 blue:0.45 alpha:1], 28) style:UIBarButtonItemStylePlain target:self action:@selector(close)];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 72;
    [NSNotificationCenter.defaultCenter addObserver:self.tableView selector:@selector(reloadData) name:TFTAISourceChangedNotification object:nil];
}

- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self.tableView]; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self.tableView reloadData]; }
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return s == 0 ? 1 : 5; }

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    return s == 0 ? TFTL(@"Miễn phí, không cần mạng", @"Free, works offline") : TFTL(@"AI trên mạng (đăng nhập bằng API key)", @"Online AI (sign in with an API key)");
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return s == 1 ? TFTL(@"Gói ChatGPT Plus, Gemini Advanced, Claude Pro không đăng nhập được vào app khác, cần API key. Gemini có key miễn phí. App chỉ hiện model mà key của bạn dùng được.",
                         @"ChatGPT Plus, Gemini Advanced and Claude Pro can't sign in other apps; an API key is needed. Gemini keys are free. Only models your key can use are shown.") : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    TFTAIProvider p = ip.section == 0 ? TFTAIProviderLocal : (TFTAIProvider)(ip.row + 1);
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.imageView.image = ProvIcon(p);
    c.textLabel.text = ProvShort(p);
    c.textLabel.font = F(19, UIFontWeightSemibold);
    c.detailTextLabel.font = F(15, UIFontWeightRegular);
    c.detailTextLabel.numberOfLines = 2;
    BOOL active = [TFTCloudAI provider] == p;
    if (p == TFTAIProviderLocal) {
        NSString *sel = [NSUserDefaults.standardUserDefaults stringForKey:@"localModelFile"];
        c.detailTextLabel.text = sel.length ? [NSString stringWithFormat:TFTL(@"Model: %@", @"Model: %@"), sel.stringByDeletingPathExtension]
                                            : TFTL(@"TFT-Qwen hoặc model .gguf của bạn", @"TFT-Qwen or your own .gguf model");
        c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    } else if (Configured(p)) {
        c.detailTextLabel.text = [NSString stringWithFormat:TFTL(@"Đã kết nối · %@", @"Connected · %@"), [TFTCloudAI modelFor:p]];
        c.detailTextLabel.textColor = UIColor.systemGreenColor;
    } else {
        NSDictionary *hint = @{@(TFTAIProviderOpenAI): TFTL(@"Thêm API key OpenAI", @"Add an OpenAI API key"),
                               @(TFTAIProviderGemini): TFTL(@"Thêm API key (miễn phí)", @"Add an API key (free)"),
                               @(TFTAIProviderClaude): TFTL(@"Thêm API key Anthropic", @"Add an Anthropic API key"),
                               @(TFTAIProviderGrok): TFTL(@"Thêm API key xAI", @"Add an xAI API key"),
                               @(TFTAIProviderCustom): TFTL(@"OpenRouter, DeepSeek, Groq, Ollama…", @"OpenRouter, DeepSeek, Groq, Ollama…")};
        c.detailTextLabel.text = hint[@(p)];
        c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    }
    if (active) {
        c.accessoryView = [[UIImageView alloc] initWithImage:TFTBadgeIcon(@"checkmark", [UIColor colorWithRed:0.2 green:0.75 blue:0.45 alpha:1], 28)];
    } else c.accessoryView = [[UIImageView alloc] initWithImage:TFTBadgeIcon(@"chevron.right", UIColor.systemGrayColor, 22)];
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    TFTAIProvider p = ip.section == 0 ? TFTAIProviderLocal : (TFTAIProvider)(ip.row + 1);
    if (Configured(p)) [TFTCloudAI setProvider:p];
    [tv reloadData];
    if (p != TFTAIProviderLocal) [self.navigationController pushViewController:[[TFTAIProviderDetailViewController alloc] initWithProvider:p] animated:YES];
    else [self.navigationController pushViewController:[TFTLocalModelsViewController new] animated:YES];
}

@end

#pragma mark Chi tiết một nguồn

typedef NS_ENUM(NSInteger, TFTDetailSection) { TFTSecLogin, TFTSecServer, TFTSecKey, TFTSecConnect, TFTSecSpeed, TFTSecModels, TFTSecActions };

@implementation TFTAIProviderDetailViewController {
    TFTAIProvider _p;
    TFTFieldCell *_keyCell, *_baseCell, *_modelCell;
    NSString *_status;
    UIColor *_statusColor;
    BOOL _busy;
    NSArray<NSNumber *> *_sections;
    NSInteger _clipBefore;
}

- (instancetype)initWithProvider:(TFTAIProvider)p {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) _p = p;
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = ProvShort(_p);
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 56;
    _keyCell = [[TFTFieldCell alloc] initWithPlaceholder:_p == TFTAIProviderCustom ? TFTL(@"API key (bỏ trống nếu không cần)", @"API key (optional)") : TFTL(@"Dán API key", @"Paste API key") secure:YES];
    _keyCell.field.text = [TFTCloudAI keyFor:_p] ?: @"";
    _keyCell.field.delegate = self;
    if (_p == TFTAIProviderCustom) {
        _baseCell = [[TFTFieldCell alloc] initWithPlaceholder:@"https://openrouter.ai/api/v1" secure:NO];
        _baseCell.field.keyboardType = UIKeyboardTypeURL;
        _baseCell.field.text = [TFTCloudAI customBaseURL];
        _baseCell.field.delegate = self;
        _modelCell = [[TFTFieldCell alloc] initWithPlaceholder:TFTL(@"Tên model (trống = tự chọn)", @"Model name (empty = auto)") secure:NO];
        _modelCell.field.text = [NSUserDefaults.standardUserDefaults boolForKey:@"aiModelManual_custom"] ? ([TFTCloudAI modelFor:_p] ?: @"") : @"";
        _modelCell.field.delegate = self;
    }
    if (Configured(_p)) { _status = [NSString stringWithFormat:TFTL(@"Đang dùng: %@", @"Using: %@"), [TFTCloudAI modelFor:_p]]; _statusColor = UIColor.systemGreenColor; }
    [_keyCell.field addTarget:self action:@selector(keyEdited) forControlEvents:UIControlEventEditingChanged];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(probeProgress:) name:TFTAIProbeProgressNotification object:nil];
    [self rebuild];
}

- (void)rebuild {
    NSMutableArray *s = [NSMutableArray array];
    if (_p != TFTAIProviderCustom) [s addObject:@(TFTSecLogin)];
    if (_p == TFTAIProviderCustom) [s addObject:@(TFTSecServer)];
    [s addObjectsFromArray:@[@(TFTSecKey), @(TFTSecConnect)]];
    if ([TFTCloudAI rankedModelsFor:_p].count) { [s addObject:@(TFTSecSpeed)]; [s addObject:@(TFTSecModels)]; }
    if (Configured(_p)) [s addObject:@(TFTSecActions)];
    _sections = s;
    [self.tableView reloadData];
}

- (BOOL)textFieldShouldReturn:(UITextField *)tf {
    [tf resignFirstResponder];
    if (tf == _keyCell.field && tf.text.length && !_busy) [self connect];   // bấm Xong trên bàn phím: kết nối luôn
    return YES;
}

// Dán key vào ô: nhận ra key là kết nối luôn, không cần bấm thêm.
- (void)keyEdited {
    NSString *s = [_keyCell.field.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!_busy && LooksLikeKey(_p, s)) { _keyCell.field.text = s; [self connect]; }
}

- (void)probeProgress:(NSNotification *)n {
    if (!_busy) return;
    _status = [NSString stringWithFormat:TFTL(@"Đang thử từng model… (%@/%@ dùng được)", @"Testing models… (%@/%@ usable)"), n.userInfo[@"ok"], n.userInfo[@"total"]];
    NSUInteger sec = [_sections indexOfObject:@(TFTSecConnect)];
    if (sec != NSNotFound && [self.tableView numberOfRowsInSection:sec] > 1)
        [self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:1 inSection:sec]] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }

- (TFTDetailSection)kind:(NSInteger)section { return (TFTDetailSection)_sections[section].integerValue; }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return _sections.count; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    switch ([self kind:s]) {
        case TFTSecLogin: return 1;
        case TFTSecSpeed: return 3;
        case TFTSecServer: return 3;
        case TFTSecKey: return 2;
        case TFTSecConnect: return _status.length ? 2 : 1;
        case TFTSecModels: return (NSInteger)MIN(20, [TFTCloudAI rankedModelsFor:_p].count);
        case TFTSecActions: return 2;
    }
    return 0;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    switch ([self kind:s]) {
        case TFTSecLogin: return @"API key";
        case TFTSecSpeed: return TFTL(@"Ưu tiên", @"Priority");
        case TFTSecServer: return TFTL(@"Máy chủ (chuẩn OpenAI)", @"Server (OpenAI-compatible)");
        case TFTSecKey: return _p == TFTAIProviderCustom ? @"API key" : nil;
        case TFTSecConnect: return nil;
        case TFTSecModels: return TFTL(@"Model key này dùng được", @"Models this key can use");
        case TFTSecActions: return nil;
    }
    return nil;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if ([self kind:s] == TFTSecLogin)
        return TFTL(@"Tạo key trên trang của hãng rồi bấm sao chép. Bấm Xong để quay lại: app tự nhận key và kết nối.", @"Create a key on the provider's page and copy it. Tap Done: the app picks up the key and connects.");
    if ([self kind:s] != TFTSecKey) return nil;
    switch (_p) {
        case TFTAIProviderOpenAI: return TFTL(@"Tạo key ở platform.openai.com › API keys. Tài khoản API cần nạp tiền.", @"Create a key at platform.openai.com › API keys. Needs API credit.");
        case TFTAIProviderGemini: return TFTL(@"Tạo key miễn phí ở aistudio.google.com › Get API key.", @"Create a free key at aistudio.google.com › Get API key.");
        case TFTAIProviderClaude: return TFTL(@"Tạo key ở console.anthropic.com › API Keys. Tài khoản API cần nạp tiền.", @"Create a key at console.anthropic.com › API Keys. Needs API credit.");
        case TFTAIProviderGrok: return TFTL(@"Tạo key ở console.x.ai › API Keys. Tài khoản API cần nạp tiền.", @"Create a key at console.x.ai › API Keys. Needs API credit.");
        default: return TFTL(@"Key được cất trong Keychain của máy, chỉ gửi tới máy chủ bạn nhập.", @"Keys stay in this phone's Keychain and go only to your server.");
    }
}

- (UITableViewCell *)actionCell:(NSString *)title icon:(NSString *)icon color:(UIColor *)color {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.textLabel.text = title;
    c.textLabel.font = F(18, UIFontWeightSemibold);
    c.textLabel.textColor = color;
    c.imageView.image = TFTBadgeIcon(icon, color, 30);
    return c;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UIColor *tint = self.view.tintColor;
    switch ([self kind:ip.section]) {
        case TFTSecLogin: {
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            c.imageView.image = TFTBadgeIcon(@"key.fill", [UIColor colorWithRed:0.95 green:0.65 blue:0.2 alpha:1], 30);
            c.textLabel.text = TFTL(@"Lấy API key", @"Get an API key");
            c.textLabel.font = F(19, UIFontWeightBold);
            c.textLabel.textColor = tint;
            c.detailTextLabel.text = _p == TFTAIProviderGemini ? TFTL(@"Miễn phí ở Google AI Studio", @"Free at Google AI Studio") : TFTL(@"Mở trang tạo key của hãng", @"Open the provider's key page");
            c.detailTextLabel.font = F(15, UIFontWeightRegular);
            c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
            c.accessoryView = [[UIImageView alloc] initWithImage:TFTBadgeIcon(@"chevron.right", UIColor.systemGrayColor, 22)];
            return c;
        }
        case TFTSecSpeed: {
            BOOL fast = [NSUserDefaults.standardUserDefaults boolForKey:[@"aiFast_" stringByAppendingString:ProvKey(_p)]];
            BOOL maxThink = !fast && [NSUserDefaults.standardUserDefaults boolForKey:[@"aiMaxThink_" stringByAppendingString:ProvKey(_p)]];
            BOOL on = (ip.row == 0 && !fast && !maxThink) || (ip.row == 1 && !fast && maxThink) || (ip.row == 2 && fast);
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            NSString *ic = ip.row == 1 ? @"sparkles" : (ip.row == 0 ? @"brain" : @"bolt.fill");
            UIColor *col = ip.row == 1 ? UIColor.systemIndigoColor : (ip.row == 0 ? UIColor.systemPurpleColor : UIColor.systemOrangeColor);
            c.imageView.image = TFTBadgeIcon(ic, col, 30);
            c.textLabel.text = ip.row == 0 ? TFTL(@"Thông minh nhất", @"Smartest")
                             : ip.row == 1 ? TFTL(@"Suy luận tối đa (Astra Max)", @"Max Reasoning (Astra Max)")
                                           : TFTL(@"Nhanh nhất", @"Fastest");
            c.textLabel.font = F(18, UIFontWeightSemibold);
            c.detailTextLabel.text = ip.row == 0 ? TFTL(@"Model cao nhất, nghĩ ít để vẫn nhanh", @"Best model, light thinking")
                                   : ip.row == 1 ? TFTL(@"Bật reasoning_effort=max cho Astra 6.3 (chậm hơn, nghĩ sâu)", @"Uses reasoning_effort=max for Astra 6.3 (slower, deeper)")
                                                 : TFTL(@"Model nhẹ (Flash, mini, Haiku…), trả lời 1–3 giây", @"Light model (Flash, mini, Haiku…), 1–3 s answers");
            c.detailTextLabel.font = F(14, UIFontWeightRegular);
            c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
            c.detailTextLabel.numberOfLines = 2;
            if (on) c.accessoryView = [[UIImageView alloc] initWithImage:TFTBadgeIcon(@"checkmark", [UIColor colorWithRed:0.2 green:0.75 blue:0.45 alpha:1], 24)];
            return c;
        }
        case TFTSecServer:
            if (ip.row == 0) return _baseCell;
            if (ip.row == 1) return [self actionCell:TFTL(@"Chọn nhanh dịch vụ…", @"Pick a service…") icon:@"list.bullet" color:tint];
            return _modelCell;
        case TFTSecKey:
            if (ip.row == 0) return _keyCell;
            return [self actionCell:TFTL(@"Dán key đã sao chép", @"Paste copied key") icon:@"doc.on.clipboard" color:tint];
        case TFTSecConnect: {
            if (ip.row == 0) {
                UITableViewCell *c = [self actionCell:_busy ? TFTL(@"Đang kiểm tra…", @"Checking…") : TFTL(@"Kết nối và chọn model cao nhất", @"Connect and pick the best model")
                                                 icon:@"checkmark.seal.fill" color:tint];
                if (_busy) { UIActivityIndicatorView *sp = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium]; [sp startAnimating]; c.accessoryView = sp; }
                return c;
            }
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = _status;
            c.textLabel.numberOfLines = 0;
            c.textLabel.font = F(16, UIFontWeightRegular);
            c.textLabel.textColor = _statusColor ?: UIColor.secondaryLabelColor;
            return c;
        }
        case TFTSecModels: {
            NSArray *ranked = [TFTCloudAI rankedModelsFor:_p];
            NSString *m = ranked[ip.row];
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            c.textLabel.text = m;
            c.textLabel.font = F(17, UIFontWeightMedium);
            c.detailTextLabel.text = ip.row == 0 ? TFTL(@"Cao nhất", @"Best") : nil;
            c.detailTextLabel.font = F(14, UIFontWeightSemibold);
            c.detailTextLabel.textColor = UIColor.systemOrangeColor;
            if ([m isEqualToString:[TFTCloudAI modelFor:_p]]) c.accessoryView = [[UIImageView alloc] initWithImage:TFTBadgeIcon(@"checkmark", [UIColor colorWithRed:0.2 green:0.75 blue:0.45 alpha:1], 24)];
            return c;
        }
        case TFTSecActions:
            if (ip.row == 0) return [self actionCell:TFTL(@"Thử hỏi AI", @"Test AI") icon:@"sparkle" color:tint];
            return [self actionCell:TFTL(@"Đăng xuất (xoá key)", @"Sign out (remove key)") icon:@"rectangle.portrait.and.arrow.right" color:UIColor.systemRedColor];
    }
    return [UITableViewCell new];
}

- (void)setStatus:(NSString *)s color:(UIColor *)c { _status = s; _statusColor = c; [self rebuild]; }

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    [self.view endEditing:YES];
    switch ([self kind:ip.section]) {
        case TFTSecLogin: [self openLogin]; break;
        case TFTSecSpeed: {
            BOOL fast = (ip.row == 2);
            BOOL maxThink = (ip.row == 1);
            [NSUserDefaults.standardUserDefaults setBool:fast forKey:[@"aiFast_" stringByAppendingString:ProvKey(_p)]];
            [NSUserDefaults.standardUserDefaults setBool:maxThink forKey:[@"aiMaxThink_" stringByAppendingString:ProvKey(_p)]];
            NSString *m = fast ? [TFTCloudAI fastestModelFor:_p] : [TFTCloudAI rankedModelsFor:_p].firstObject;
            if (m) [TFTCloudAI setModel:m for:_p];
            [NSUserDefaults.standardUserDefaults setBool:fast forKey:[@"aiModelManual_" stringByAppendingString:ProvKey(_p)]];
            [TFTCloudAI setProvider:_p];
            [self setStatus:[NSString stringWithFormat:TFTL(@"Đang dùng: %@%@", @"Using: %@%@"), m ?: @"?", maxThink ? @" (Max)" : @""] color:UIColor.systemGreenColor];
            break;
        }
        case TFTSecServer: if (ip.row == 1) [self pickPreset]; break;
        case TFTSecKey:
            if (ip.row == 1) {
                NSString *s = [UIPasteboard.generalPasteboard.string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                if (!s.length) { [self setStatus:TFTL(@"Bộ nhớ tạm trống. Hãy sao chép key trước.", @"Clipboard is empty. Copy the key first.") color:UIColor.systemOrangeColor]; return; }
                _keyCell.field.text = s;
                [self connect];
            }
            break;
        case TFTSecConnect: if (ip.row == 0 && !_busy) [self connect]; break;
        case TFTSecModels: {
            NSArray *ranked = [TFTCloudAI rankedModelsFor:_p];
            NSString *m = ranked[ip.row];
            [TFTCloudAI setModel:m for:_p];
            [NSUserDefaults.standardUserDefaults setBool:ip.row != 0 forKey:[@"aiModelManual_" stringByAppendingString:ProvKey(_p)]];
            [TFTCloudAI setProvider:_p];
            [self setStatus:[NSString stringWithFormat:TFTL(@"Đang dùng: %@", @"Using: %@"), m] color:UIColor.systemGreenColor];
            break;
        }
        case TFTSecActions: if (ip.row == 0) [self testAI]; else [self signOut]; break;
    }
}

- (void)pickPreset {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:TFTL(@"Chọn dịch vụ", @"Pick a service") message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *presets = @[@[@"OpenRouter", @"https://openrouter.ai/api/v1"], @[@"DeepSeek", @"https://api.deepseek.com/v1"],
                         @[@"Groq", @"https://api.groq.com/openai/v1"], @[@"Mistral", @"https://api.mistral.ai/v1"],
                         @[@"Qwen (Alibaba)", @"https://dashscope-intl.aliyuncs.com/compatible-mode/v1"], @[@"Kimi (Moonshot)", @"https://api.moonshot.ai/v1"],
                         @[@"Together AI", @"https://api.together.xyz/v1"],
                         @[TFTL(@"Ollama trên máy tính", @"Ollama on a computer"), @"http://192.168.1.10:11434/v1"],
                         @[TFTL(@"LM Studio trên máy tính", @"LM Studio on a computer"), @"http://192.168.1.10:1234/v1"]];
    for (NSArray *pr in presets) {
        [ac addAction:[UIAlertAction actionWithTitle:pr[0] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            self->_baseCell.field.text = pr[1];
            [TFTCloudAI setCustomBaseURL:pr[1]];
            if ([pr[1] hasPrefix:@"http://192"]) [self setStatus:TFTL(@"Sửa 192.168.1.10 thành địa chỉ IP của máy tính đang chạy AI (cùng Wi-Fi).", @"Replace 192.168.1.10 with the IP of the computer running the AI (same Wi-Fi).") color:UIColor.systemOrangeColor];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:TFTL(@"Huỷ", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView = self.view;
    ac.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2, self.view.bounds.size.height / 2, 1, 1);
    [self presentViewController:ac animated:YES completion:nil];
}

- (NSString *)keyPageURL {
    NSDictionary *urls = @{@(TFTAIProviderOpenAI): @"https://platform.openai.com/api-keys", @(TFTAIProviderGemini): @"https://aistudio.google.com/apikey",
                           @(TFTAIProviderClaude): @"https://console.anthropic.com/settings/keys", @(TFTAIProviderGrok): @"https://console.x.ai/team/default/api-keys"};
    return urls[@(_p)];
}

// Đăng nhập: mở trang tài khoản của hãng ngay trong app (trình duyệt Safari trong app, bạn tự đăng nhập).
- (void)openLogin {
    NSString *u = [self keyPageURL];
    if (!u) return;
    _clipBefore = UIPasteboard.generalPasteboard.changeCount;
    SFSafariViewController *sv = [[SFSafariViewController alloc] initWithURL:[NSURL URLWithString:u]];
    sv.delegate = self;
    sv.dismissButtonStyle = SFSafariViewControllerDismissButtonStyleDone;
    [self presentViewController:sv animated:YES completion:nil];
    [self setStatus:TFTL(@"Tạo key rồi bấm sao chép, sau đó bấm “Xong” để quay lại.", @"Create a key and copy it, then tap “Done”.") color:UIColor.secondaryLabelColor];
}

static BOOL LooksLikeKey(TFTAIProvider p, NSString *s) {
    if (s.length < 20 || s.length > 300 || [s rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location != NSNotFound) return NO;
    switch (p) {
        case TFTAIProviderOpenAI: return [s hasPrefix:@"sk-"] && ![s hasPrefix:@"sk-ant-"];
        case TFTAIProviderGemini: return [s hasPrefix:@"AIza"];
        case TFTAIProviderClaude: return [s hasPrefix:@"sk-ant-"];
        case TFTAIProviderGrok: return [s hasPrefix:@"xai-"];
        default: return NO;
    }
}

- (void)safariViewControllerDidFinish:(SFSafariViewController *)controller {
    // Vừa sao chép key mới trên trang hãng: tự điền và kết nối.
    if (UIPasteboard.generalPasteboard.changeCount == _clipBefore || !UIPasteboard.generalPasteboard.hasStrings) {
        [self setStatus:TFTL(@"Chưa thấy key mới được sao chép. Tạo key, bấm sao chép rồi thử lại.", @"No new key copied yet. Create a key, copy it and try again.") color:UIColor.systemOrangeColor];
        return;
    }
    NSString *s = [UIPasteboard.generalPasteboard.string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!LooksLikeKey(_p, s)) {
        [self setStatus:TFTL(@"Thứ vừa sao chép không giống API key. Hãy sao chép đúng key.", @"What you copied doesn't look like an API key.") color:UIColor.systemOrangeColor];
        return;
    }
    _keyCell.field.text = s;
    [self connect];
}

- (void)connect {
    [self.view endEditing:YES];
    TFTAIProvider p = _p;
    NSString *key = _keyCell.field.text ?: @"";
    NSString *typed = [_modelCell.field.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    if (p == TFTAIProviderCustom) {
        [TFTCloudAI setCustomBaseURL:_baseCell.field.text];
        if (typed.length) { [TFTCloudAI setKey:key for:p]; [TFTCloudAI setModel:typed for:p]; }
        [NSUserDefaults.standardUserDefaults setBool:typed.length > 0 forKey:@"aiModelManual_custom"];
    }
    if (_busy) return;
    _busy = YES;
    [self setStatus:TFTL(@"Đang kiểm tra key…", @"Checking the key…") color:UIColor.secondaryLabelColor];
    __weak typeof(self) weakSelf = self;
    [TFTCloudAI fetchModelsFor:p key:key completion:^(NSArray *ranked, NSString *error) {
        typeof(self) me = weakSelf;
        if (!me) return;
        me->_busy = NO;
        if (error && p == TFTAIProviderCustom && typed.length) {
            [TFTCloudAI setProvider:p];
            [me setStatus:[NSString stringWithFormat:TFTL(@"Máy chủ không có danh sách model, sẽ dùng: %@. Bấm “Thử hỏi AI” để kiểm tra.", @"No model list; using %@. Tap “Test AI” to check."), typed] color:UIColor.labelColor];
            return;
        }
        if (error) { [me setStatus:error color:UIColor.systemRedColor]; return; }
        if (p == TFTAIProviderCustom && typed.length) [TFTCloudAI setModel:typed for:p];
        [TFTCloudAI setProvider:p];
        [me setStatus:[NSString stringWithFormat:TFTL(@"Đã kết nối. Dùng được %lu model, đang dùng: %@", @"Connected. %lu usable models, using: %@"),
                       (unsigned long)ranked.count, [TFTCloudAI modelFor:p]] color:UIColor.systemGreenColor];
    }];
}

- (void)testAI {
    [self setStatus:TFTL(@"Đang hỏi thử…", @"Asking…") color:UIColor.secondaryLabelColor];
    NSDate *t0 = [NSDate date];
    TFTAIProvider before = [TFTCloudAI provider];
    [TFTCloudAI setProvider:_p];
    __weak typeof(self) weakSelf = self;
    [TFTCloudAI generateSystem:TFTL(@"Bạn là huấn luyện viên Đấu Trường Chân Lý. Trả lời tiếng Việt, ngắn gọn.", @"You are a TFT coach. Answer briefly.")
                        prompt:TFTL(@"Nói 1 câu: khi nào nên lên cấp 8?", @"In one sentence: when should I level to 8?")
                    completion:^(NSString *text, NSString *error) {
        typeof(self) me = weakSelf;
        if (!me) return;
        if (error) { if (before != me->_p) [TFTCloudAI setProvider:before]; [me setStatus:error color:UIColor.systemRedColor]; return; }
        [me setStatus:[NSString stringWithFormat:TFTL(@"%@ trả lời sau %.1f giây:\n%@", @"%@ answered in %.1fs:\n%@"), [TFTCloudAI modelFor:me->_p], -[t0 timeIntervalSinceNow], text] color:UIColor.labelColor];
    }];
}

- (void)signOut {
    [TFTCloudAI setKey:nil for:_p];
    [NSUserDefaults.standardUserDefaults removeObjectForKey:[@"aiModels_" stringByAppendingString:ProvKey(_p)]];
    [NSUserDefaults.standardUserDefaults setBool:NO forKey:[@"aiModelManual_" stringByAppendingString:ProvKey(_p)]];
    if (_p == TFTAIProviderCustom) [TFTCloudAI setCustomBaseURL:@""];
    [TFTCloudAI setModel:nil for:_p];
    if ([TFTCloudAI provider] == _p) [TFTCloudAI setProvider:TFTAIProviderLocal];
    _keyCell.field.text = @"";
    [self setStatus:TFTL(@"Đã đăng xuất. Đang dùng AI trong máy.", @"Signed out. Using on-device AI.") color:UIColor.secondaryLabelColor];
}

@end


#pragma mark Model trong máy (TFT-Qwen + model cá nhân .gguf)

@implementation TFTLocalModelsViewController {
    NSArray<NSString *> *_files;
    NSString *_note;
}

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (NSURL *)docs { return [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = TFTL(@"AI trong máy", @"On-device AI");
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 64;
    [self reload];
}

- (void)reload {
    NSMutableArray *f = [NSMutableArray array];
    for (NSString *n in [NSFileManager.defaultManager contentsOfDirectoryAtPath:[self docs].path error:nil])
        if ([n.pathExtension.lowercaseString isEqualToString:@"gguf"]) [f addObject:n];
    [f sortUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    _files = f;
    [self.tableView reloadData];
}

- (NSString *)selected {
    NSString *s = [NSUserDefaults.standardUserDefaults stringForKey:@"localModelFile"];
    if (s.length && [_files containsObject:s]) return s;
    return [_files containsObject:@"tft-qwen3-0.6b-q8_0.gguf"] ? @"tft-qwen3-0.6b-q8_0.gguf" : _files.firstObject;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return s == 0 ? MAX(1, (NSInteger)_files.count) : 1; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s { return s == 0 ? TFTL(@"Model trong máy", @"Models on this phone") : nil; }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 0) return _note;
    return TFTL(@"Nhận mọi model định dạng .gguf (Qwen, Llama, Gemma, Mistral, Phi, DeepSeek…), cả bản lượng tử hoá Q4, Q5, Q8. File .safetensors, .bin, .pt, .onnx, .mlmodel phải đổi sang .gguf trước. iPhone 6 GB RAM chạy tốt model ≤ 3B (Q4).",
                @"Accepts any .gguf model (Qwen, Llama, Gemma, Mistral, Phi, DeepSeek…), including Q4/Q5/Q8 quantizations. Convert .safetensors/.bin/.pt/.onnx/.mlmodel to .gguf first. 6 GB iPhones run ≤ 3B (Q4) models well.");
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.textLabel.font = F(18, UIFontWeightSemibold);
    c.detailTextLabel.font = F(14, UIFontWeightRegular);
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    if (ip.section == 1) {
        c.imageView.image = TFTBadgeIcon(@"plus", [UIColor colorWithRed:0.3 green:0.75 blue:0.45 alpha:1], 30);
        c.textLabel.text = TFTL(@"Thêm model .gguf của bạn", @"Add your own .gguf model");
        c.textLabel.textColor = self.view.tintColor;
        c.detailTextLabel.text = TFTL(@"Chọn file trong app Tệp, iCloud, Google Drive…", @"Pick from Files, iCloud, Google Drive…");
        return c;
    }
    if (!_files.count) {
        c.textLabel.text = TFTL(@"Chưa có model", @"No model yet");
        c.detailTextLabel.text = TFTL(@"Tải TFT-Qwen ở tab HUD & AI hoặc thêm model của bạn", @"Download TFT-Qwen in HUD & AI or add your own");
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    NSString *f = _files[ip.row];
    BOOL tft = [f isEqualToString:@"tft-qwen3-0.6b-q8_0.gguf"];
    long long size = [[NSFileManager.defaultManager attributesOfItemAtPath:[[self docs].path stringByAppendingPathComponent:f] error:nil] fileSize];
    c.imageView.image = ProvIcon(TFTAIProviderLocal);
    c.textLabel.text = tft ? TFTL(@"TFT Coach (TFT-Qwen 0.6B)", @"TFT Coach (TFT-Qwen 0.6B)") : f.stringByDeletingPathExtension;
    c.textLabel.numberOfLines = 2;
    c.detailTextLabel.text = [NSString stringWithFormat:@"%@%.0f MB", tft ? TFTL(@"Mặc định · ", @"Default · ") : @"", size / 1048576.0];
    if ([f isEqualToString:[self selected]]) c.accessoryView = [[UIImageView alloc] initWithImage:TFTBadgeIcon(@"checkmark", [UIColor colorWithRed:0.2 green:0.75 blue:0.45 alpha:1], 24)];
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 1) {
        UTType *gguf = [UTType typeWithFilenameExtension:@"gguf"];
        UIDocumentPickerViewController *dp = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:gguf ? @[gguf, UTTypeData] : @[UTTypeData] asCopy:YES];
        dp.delegate = self;
        [self presentViewController:dp animated:YES completion:nil];
        return;
    }
    if (!_files.count) return;
    [NSUserDefaults.standardUserDefaults setObject:_files[ip.row] forKey:@"localModelFile"];
    [TFTCloudAI setProvider:TFTAIProviderLocal];
    [NSNotificationCenter.defaultCenter postNotificationName:TFTLocalModelChangedNotification object:nil];
    _note = TFTL(@"Đang nạp model đã chọn…", @"Loading the selected model…");
    [self reload];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section != 0 || !_files.count) return nil;
    NSString *f = _files[ip.row];
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:TFTL(@"Xoá", @"Delete")
                                                                   handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
        [NSFileManager.defaultManager removeItemAtPath:[[self docs].path stringByAppendingPathComponent:f] error:nil];
        if ([[NSUserDefaults.standardUserDefaults stringForKey:@"localModelFile"] isEqualToString:f]) {
            [NSUserDefaults.standardUserDefaults removeObjectForKey:@"localModelFile"];
            [NSNotificationCenter.defaultCenter postNotificationName:TFTLocalModelChangedNotification object:nil];
        }
        [self reload];
        done(YES);
    }];
    return [UISwipeActionsConfiguration configurationWithActions:@[del]];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *src = urls.firstObject;
    if (!src) return;
    if (![src.pathExtension.lowercaseString isEqualToString:@"gguf"]) {
        _note = TFTL(@"Chỉ nhận file đuôi .gguf. Hãy đổi model sang .gguf trước.", @"Only .gguf files. Convert the model to .gguf first.");
        [self.tableView reloadData];
        return;
    }
    _note = TFTL(@"Đang chép model vào app…", @"Copying the model…");
    [self.tableView reloadData];
    NSString *fname = [[src.lastPathComponent componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/:\\"]] componentsJoinedByString:@"_"];
    NSURL *dest = [[self docs] URLByAppendingPathComponent:fname];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL access = [src startAccessingSecurityScopedResource];
        NSError *err = nil;
        [NSFileManager.defaultManager removeItemAtURL:dest error:nil];
        BOOL ok = [NSFileManager.defaultManager moveItemAtURL:src toURL:dest error:&err] || [NSFileManager.defaultManager copyItemAtURL:src toURL:dest error:&err];
        if (access) [src stopAccessingSecurityScopedResource];
        long long size = [[NSFileManager.defaultManager attributesOfItemAtPath:dest.path error:nil] fileSize];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!ok || size < 20 * 1024 * 1024) {
                [NSFileManager.defaultManager removeItemAtURL:dest error:nil];
                self->_note = ok ? TFTL(@"File quá nhỏ, không phải model đầy đủ.", @"File too small to be a full model.") : err.localizedDescription;
            } else {
                [NSUserDefaults.standardUserDefaults setObject:fname forKey:@"localModelFile"];
                [TFTCloudAI setProvider:TFTAIProviderLocal];
                [NSNotificationCenter.defaultCenter postNotificationName:TFTLocalModelChangedNotification object:nil];
                self->_note = [NSString stringWithFormat:TFTL(@"Đã thêm %@ và đang dùng model này.", @"Added %@ and using it."), fname.stringByDeletingPathExtension];
            }
            [self reload];
        });
    });
}

@end
