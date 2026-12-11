#import "tft_cloud_ai.h"
#import "tft_lang.h"
#import "tft_comp_views.h"
#import <Security/Security.h>

NSString *const TFTAISourceChangedNotification = @"TFTAISourceChangedNotification";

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

static NSString *KCRead(NSString *account) {
    NSMutableDictionary *q = KCQuery(account);
    q[(__bridge id)kSecReturnData] = @YES;
    q[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef out = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)q, &out) != errSecSuccess || !out) return nil;
    NSData *d = CFBridgingRelease(out);
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}

static void KCWrite(NSString *account, NSString *value) {
    NSMutableDictionary *q = KCQuery(account);
    SecItemDelete((__bridge CFDictionaryRef)q);
    if (!value.length) return;
    q[(__bridge id)kSecValueData] = [value dataUsingEncoding:NSUTF8StringEncoding];
    q[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    SecItemAdd((__bridge CFDictionaryRef)q, NULL);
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
        s += Has(n, @"nano") ? -1 : Has(n, @"mini") ? 0 : Has(n, @"fast") ? 1 : 2;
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

static void SendJSON(NSString *method, NSString *url, NSDictionary *headers, NSDictionary *body,
                     void (^done)(NSInteger status, id json, NSString *err)) {
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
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
    return m.length ? [NSString stringWithFormat:@"%@ · %@", name, m] : name;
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
    SendJSON(@"GET", url, h, nil, ^(NSInteger status, id json, NSString *err) {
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
                [NSUserDefaults.standardUserDefaults setBool:NO forKey:[@"aiModelManual_" stringByAppendingString:ProvKey(p)]];
                [TFTCloudAI setModel:ranked.firstObject for:p];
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
            body = p == TFTAIProviderOpenAI ? @{@"model": model, @"max_completion_tokens": @16, @"messages": @[@{@"role": @"user", @"content": @"hi"}]}
                                            : @{@"model": model, @"max_tokens": @8, @"messages": @[@{@"role": @"user", @"content": @"hi"}]};
        }
        dispatch_group_enter(g);
        SendJSON(@"POST", url, h, body, ^(NSInteger status, id json, NSString *err) {
            if (!err || !ModelUnavailable(status, err)) ok[model] = @YES;   // lỗi tạm thời: vẫn giữ
            else lastErr = err;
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

static void Attempt(TFTAIProvider p, NSString *key, NSArray *models, NSUInteger idx, BOOL extras,
                    NSString *system, NSString *prompt, void (^done)(NSString *, NSString *)) {
    NSString *model = models[idx];
    NSString *url; NSDictionary *h; NSMutableDictionary *body;
    if (p == TFTAIProviderGemini) {
        url = [NSString stringWithFormat:@"https://generativelanguage.googleapis.com/v1beta/models/%@:generateContent?key=%@", model, Enc(key)];
        h = @{};
        body = [@{@"systemInstruction": @{@"parts": @[@{@"text": system}]},
                  @"contents": @[@{@"role": @"user", @"parts": @[@{@"text": prompt}]}],
                  @"generationConfig": @{@"maxOutputTokens": @4096, @"temperature": @0.3}} mutableCopy];
    } else if (p == TFTAIProviderClaude) {
        url = @"https://api.anthropic.com/v1/messages";
        h = @{@"x-api-key": key, @"anthropic-version": @"2023-06-01"};
        body = [@{@"model": model, @"max_tokens": @700, @"system": system,
                  @"messages": @[@{@"role": @"user", @"content": prompt}]} mutableCopy];
    } else {
        url = [OpenAIBase(p) stringByAppendingString:@"/chat/completions"];
        h = key.length ? @{@"Authorization": [@"Bearer " stringByAppendingString:key]} : @{};
        body = [@{@"model": model,
                  @"messages": @[@{@"role": @"system", @"content": system}, @{@"role": @"user", @"content": prompt}]} mutableCopy];
        if (p == TFTAIProviderOpenAI) {
            body[@"max_completion_tokens"] = @4000;
            NSString *m = model.lowercaseString;
            // Model suy luận: nghĩ ít để trả lời nhanh trên HUD.
            if (extras && ([m hasPrefix:@"gpt-5"] || [m hasPrefix:@"o3"] || [m hasPrefix:@"o4"] || [m hasPrefix:@"o1"])) body[@"reasoning_effort"] = @"low";
        } else body[@"max_tokens"] = p == TFTAIProviderCustom ? @1500 : @4000;
    }
    SendJSON(@"POST", url, h, body, ^(NSInteger status, id json, NSString *err) {
        if (!err) {
            NSString *t = TextFromResponse(p, json);
            if (t.length) { done(t, nil); return; }
            err = TFTL(@"AI trả về rỗng.", @"Empty answer.");
        }
        if (extras && status == 400 && (Has(err.lowercaseString, @"reasoning") || Has(err.lowercaseString, @"unsupported"))) {
            Attempt(p, key, models, idx, NO, system, prompt, done); return;
        }
        if (ModelUnavailable(status, err)) ForgetModel(p, model);
        if (ModelError(status, err) && idx + 1 < models.count && idx < 4) {
            Attempt(p, key, models, idx + 1, YES, system, prompt, done); return;
        }
        if (idx > 0 && !ModelError(status, err)) [TFTCloudAI setModel:model for:p];
        done(nil, err);
    });
}

+ (void)generateSystem:(NSString *)system prompt:(NSString *)prompt completion:(void (^)(NSString *, NSString *))done {
    TFTAIProvider p = [self provider];
    NSString *key = [self keyFor:p];
    if (p == TFTAIProviderLocal || (!key.length && p != TFTAIProviderCustom) || ![self active]) { done(nil, TFTL(@"Chưa cài nguồn AI. Vào “Nguồn AI” để nhập.", @"AI source not set up. Open “AI source”.")); return; }
    key = key ?: @"";
    NSString *model = [self modelFor:p];
    NSMutableArray *models = [NSMutableArray array];
    if (model.length) [models addObject:model];
    for (NSString *m in [self rankedModelsFor:p]) if (![models containsObject:m]) [models addObject:m];
    if (!models.count) {
        [self fetchModelsFor:p key:key completion:^(NSArray *ranked, NSString *error) {
            if (!ranked.count) { done(nil, error); return; }
            Attempt(p, key, ranked, 0, YES, system, prompt, done);
        }];
        return;
    }
    Attempt(p, key, models, 0, YES, system, prompt, ^(NSString *text, NSString *err) {
        // Model dự phòng chạy được: nhớ lại để lần sau dùng luôn.
        done(text, err);
    });
}

@end

#pragma mark - Màn hình chọn nguồn AI

@implementation TFTAISourceViewController {
    UISegmentedControl *_seg;
    UILabel *_info;
    UITextField *_keyField;
    UIButton *_checkButton, *_modelButton, *_getKeyButton, *_testButton, *_clearButton, *_pasteButton;
    UILabel *_status;
    UIStackView *_cloudBox, *_customBox;
    UITextField *_baseField, *_modelField;
    UIButton *_presetButton;
}

- (UIButton *)button:(NSString *)title icon:(NSString *)icon filled:(BOOL)filled action:(SEL)sel {
    UIButtonConfiguration *c = filled ? [UIButtonConfiguration filledButtonConfiguration] : [UIButtonConfiguration tintedButtonConfiguration];
    c.title = title;
    c.image = [UIImage systemImageNamed:icon];
    c.imagePadding = 10;
    c.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    c.contentInsets = NSDirectionalEdgeInsetsMake(14, 14, 14, 14);
    c.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *a) {
        NSMutableDictionary *m = [a mutableCopy];
        m[NSFontAttributeName] = TFTRoundedFont(19, UIFontWeightSemibold);
        return m;
    };
    UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:nil];
    if (sel) [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (UITextField *)field:(NSString *)placeholder {
    UITextField *f = [UITextField new];
    f.borderStyle = UITextBorderStyleRoundedRect;
    f.font = TFTRoundedFont(18, UIFontWeightRegular);
    f.autocorrectionType = UITextAutocorrectionTypeNo;
    f.autocapitalizationType = UITextAutocapitalizationTypeNone;
    f.clearButtonMode = UITextFieldViewModeWhileEditing;
    f.placeholder = placeholder;
    [f.heightAnchor constraintEqualToConstant:50].active = YES;
    return f;
}

- (UILabel *)label:(CGFloat)size {
    UILabel *l = [UILabel new];
    l.numberOfLines = 0;
    l.font = TFTRoundedFont(size, UIFontWeightRegular);
    return l;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = TFTL(@"Nguồn AI", @"AI source");
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];

    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    [self.view addSubview:scroll];
    UIStackView *st = [UIStackView new];
    st.axis = UILayoutConstraintAxisVertical;
    st.spacing = 14;
    st.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:st];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor],
        [st.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:16],
        [st.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-24],
        [st.leadingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.leadingAnchor constant:16],
        [st.trailingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.trailingAnchor constant:-16],
    ]];

    _seg = [[UISegmentedControl alloc] initWithItems:@[TFTL(@"Có sẵn", @"Built-in"), @"GPT", @"Gemini", @"Claude", @"Grok", TFTL(@"Khác", @"Other")]];
    [_seg setTitleTextAttributes:@{NSFontAttributeName: TFTRoundedFont(15, UIFontWeightSemibold)} forState:UIControlStateNormal];
    [_seg.heightAnchor constraintEqualToConstant:50].active = YES;
    _seg.selectedSegmentIndex = [TFTCloudAI provider];
    [_seg addTarget:self action:@selector(segChanged) forControlEvents:UIControlEventValueChanged];
    [st addArrangedSubview:_seg];

    _info = [self label:18];
    _info.textColor = UIColor.secondaryLabelColor;
    [st addArrangedSubview:_info];

    _cloudBox = [UIStackView new];
    _cloudBox.axis = UILayoutConstraintAxisVertical;
    _cloudBox.spacing = 12;
    [st addArrangedSubview:_cloudBox];

    // Nguồn Tuỳ chỉnh: địa chỉ máy chủ tương thích OpenAI + tên model.
    _customBox = [UIStackView new];
    _customBox.axis = UILayoutConstraintAxisVertical;
    _customBox.spacing = 10;
    _baseField = [self field:TFTL(@"Địa chỉ máy chủ, vd https://openrouter.ai/api/v1", @"Server URL, e.g. https://openrouter.ai/api/v1")];
    _baseField.keyboardType = UIKeyboardTypeURL;
    [_customBox addArrangedSubview:_baseField];
    _presetButton = [self button:TFTL(@"Chọn nhanh: OpenRouter, DeepSeek, Groq…", @"Presets: OpenRouter, DeepSeek, Groq…") icon:@"list.bullet" filled:NO action:nil];
    _presetButton.showsMenuAsPrimaryAction = YES;
    NSArray *presets = @[@[@"OpenRouter", @"https://openrouter.ai/api/v1"], @[@"DeepSeek", @"https://api.deepseek.com/v1"],
                         @[@"Groq", @"https://api.groq.com/openai/v1"], @[@"Mistral", @"https://api.mistral.ai/v1"],
                         @[@"Together AI", @"https://api.together.xyz/v1"], @[@"Qwen (Alibaba)", @"https://dashscope-intl.aliyuncs.com/compatible-mode/v1"],
                         @[@"Kimi (Moonshot)", @"https://api.moonshot.ai/v1"], @[@"Ollama (máy tính cùng Wi-Fi)", @"http://192.168.1.10:11434/v1"],
                         @[@"LM Studio (máy tính cùng Wi-Fi)", @"http://192.168.1.10:1234/v1"]];
    NSMutableArray *pa = [NSMutableArray array];
    __weak typeof(self) weakP = self;
    for (NSArray *pr in presets) {
        [pa addObject:[UIAction actionWithTitle:pr[0] image:nil identifier:nil handler:^(UIAction *x) {
            typeof(self) me = weakP;
            me->_baseField.text = pr[1];
            [TFTCloudAI setCustomBaseURL:pr[1]];
            me->_status.text = [pr[1] hasPrefix:@"http://192"] ? TFTL(@"Sửa 192.168.1.10 thành địa chỉ IP máy tính đang chạy AI.", @"Replace 192.168.1.10 with your computer's IP.") : @"";
        }]];
    }
    _presetButton.menu = [UIMenu menuWithTitle:@"" children:pa];
    [_customBox addArrangedSubview:_presetButton];
    _modelField = [self field:TFTL(@"Tên model (để trống: tự chọn model cao nhất)", @"Model name (empty: pick the best)")];
    [_customBox addArrangedSubview:_modelField];
    [_cloudBox addArrangedSubview:_customBox];

    _keyField = [UITextField new];
    _keyField.secureTextEntry = YES;
    _keyField.borderStyle = UITextBorderStyleRoundedRect;
    _keyField.font = TFTRoundedFont(19, UIFontWeightRegular);
    _keyField.autocorrectionType = UITextAutocorrectionTypeNo;
    _keyField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _keyField.clearButtonMode = UITextFieldViewModeWhileEditing;
    _keyField.placeholder = TFTL(@"Dán API key vào đây", @"Paste API key here");
    [_keyField.heightAnchor constraintEqualToConstant:52].active = YES;
    [_cloudBox addArrangedSubview:_keyField];

    _pasteButton = [self button:TFTL(@"Dán key", @"Paste key") icon:@"doc.on.clipboard.fill" filled:NO action:@selector(pasteKey)];
    _getKeyButton = [self button:TFTL(@"Lấy key", @"Get key") icon:@"key.fill" filled:NO action:@selector(openKeyPage)];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[_pasteButton, _getKeyButton]];
    row.spacing = 10;
    row.distribution = UIStackViewDistributionFillEqually;
    [_cloudBox addArrangedSubview:row];

    _checkButton = [self button:TFTL(@"Kiểm tra key · chọn model cao nhất", @"Check key · pick best model") icon:@"checkmark.seal.fill" filled:YES action:@selector(checkKey)];
    [_cloudBox addArrangedSubview:_checkButton];

    _modelButton = [self button:@"" icon:@"cpu.fill" filled:NO action:nil];
    _modelButton.showsMenuAsPrimaryAction = YES;
    _modelButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    [_cloudBox addArrangedSubview:_modelButton];

    _testButton = [self button:TFTL(@"Thử AI", @"Test AI") icon:@"sparkle" filled:NO action:@selector(testAI)];
    _clearButton = [self button:TFTL(@"Xoá key", @"Remove key") icon:@"trash.fill" filled:NO action:@selector(clearKey)];
    UIStackView *row2 = [[UIStackView alloc] initWithArrangedSubviews:@[_testButton, _clearButton]];
    row2.spacing = 10;
    row2.distribution = UIStackViewDistributionFillEqually;
    [_cloudBox addArrangedSubview:row2];

    _status = [self label:18];
    [st addArrangedSubview:_status];

    UILabel *note = [self label:15];
    note.textColor = UIColor.tertiaryLabelColor;
    note.text = TFTL(@"Key được cất trong Keychain của máy, chỉ gửi tới hãng AI bạn chọn. Gói ChatGPT Plus / Gemini Advanced / Claude Pro / SuperGrok không cho app khác đăng nhập — cần API key riêng (tính phí theo lượt dùng; Gemini có gói miễn phí).",
                     @"Keys stay in this phone's Keychain and go only to the AI company you pick. ChatGPT Plus / Gemini Advanced / Claude Pro / SuperGrok subscriptions can't sign in other apps — an API key is needed (pay per use; Gemini has a free tier).");
    [st addArrangedSubview:note];

    [self refresh];
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (TFTAIProvider)shown { return (TFTAIProvider)_seg.selectedSegmentIndex; }

- (void)segChanged {
    [_keyField resignFirstResponder];
    [TFTCloudAI setProvider:[self shown]];
    _status.text = @"";
    [self refresh];
}

- (void)refresh {
    TFTAIProvider p = [self shown];
    _cloudBox.hidden = (p == TFTAIProviderLocal);
    switch (p) {
        case TFTAIProviderLocal:
            _info.text = TFTL(@"Model TFT-Qwen chạy ngay trong máy, không cần mạng, miễn phí. Máy yếu có thể hơi chậm.",
                              @"The TFT-Qwen model runs on the phone, offline and free. Slower on older phones."); break;
        case TFTAIProviderOpenAI:
            _info.text = TFTL(@"Lấy key ở platform.openai.com › API keys (cần nạp tiền vào tài khoản API).",
                              @"Get a key at platform.openai.com › API keys (needs API credit)."); break;
        case TFTAIProviderGemini:
            _info.text = TFTL(@"Lấy key miễn phí ở aistudio.google.com › Get API key. Khuyên dùng: nhanh, có gói miễn phí.",
                              @"Get a free key at aistudio.google.com › Get API key. Recommended: fast, free tier."); break;
        case TFTAIProviderClaude:
            _info.text = TFTL(@"Lấy key ở console.anthropic.com › API Keys (cần nạp tiền vào tài khoản API).",
                              @"Get a key at console.anthropic.com › API Keys (needs API credit)."); break;
        case TFTAIProviderGrok:
            _info.text = TFTL(@"Lấy key ở console.x.ai › API Keys (cần nạp tiền vào tài khoản API).",
                              @"Get a key at console.x.ai › API Keys (needs API credit)."); break;
        case TFTAIProviderCustom:
            _info.text = TFTL(@"Thêm AI của riêng bạn: mọi dịch vụ hỗ trợ chuẩn OpenAI (OpenRouter, DeepSeek, Groq, Mistral, Qwen, Kimi…) hoặc máy chủ AI tự chạy (Ollama, LM Studio). Nhập địa chỉ, key (nếu có) và tên model.",
                              @"Add your own AI: any OpenAI-compatible service (OpenRouter, DeepSeek, Groq, Mistral, Qwen, Kimi…) or a self-hosted server (Ollama, LM Studio). Enter the URL, key (if any) and model."); break;
    }
    _customBox.hidden = (p != TFTAIProviderCustom);
    if (p == TFTAIProviderCustom) { _baseField.text = [TFTCloudAI customBaseURL]; _modelField.text = [TFTCloudAI modelFor:p] ?: @""; }
    _getKeyButton.hidden = (p == TFTAIProviderCustom);
    if (p == TFTAIProviderLocal) return;
    NSString *key = [TFTCloudAI keyFor:p];
    _keyField.text = key ?: @"";
    _keyField.placeholder = p == TFTAIProviderCustom ? TFTL(@"API key (bỏ trống nếu máy chủ không cần)", @"API key (leave empty if not needed)") : TFTL(@"Dán API key vào đây", @"Paste API key here");
    NSArray *ranked = [TFTCloudAI rankedModelsFor:p];
    NSString *cur = [TFTCloudAI modelFor:p];
    UIButtonConfiguration *c = _modelButton.configuration;
    if (!ranked.count) {
        c.title = TFTL(@"Model: kiểm tra key để xem danh sách", @"Model: check the key to list models");
        _modelButton.menu = nil;
        _modelButton.enabled = NO;
    } else {
        BOOL best = [cur isEqualToString:ranked.firstObject];
        c.title = [NSString stringWithFormat:TFTL(@"Model: %@%@", @"Model: %@%@"), cur ?: ranked.firstObject, best ? TFTL(@" (cao nhất)", @" (best)") : @""];
        NSMutableArray *acts = [NSMutableArray array];
        __weak typeof(self) weakSelf = self;
        NSUInteger i = 0;
        for (NSString *m in ranked) {
            if (i++ >= 30) break;
            UIAction *a = [UIAction actionWithTitle:m image:nil identifier:nil handler:^(UIAction *x) {
                [TFTCloudAI setModel:m for:p];
                [NSUserDefaults.standardUserDefaults setBool:![m isEqualToString:ranked.firstObject] forKey:[@"aiModelManual_" stringByAppendingString:ProvKey(p)]];
                [weakSelf refresh];
            }];
            if ([m isEqualToString:cur]) a.state = UIMenuElementStateOn;
            [acts addObject:a];
        }
        _modelButton.menu = [UIMenu menuWithTitle:TFTL(@"Model từ cao xuống thấp", @"Models, best first") children:acts];
        _modelButton.enabled = YES;
    }
    _modelButton.configuration = c;
    _testButton.enabled = key.length > 0 || (p == TFTAIProviderCustom && [TFTCloudAI active]);
    _clearButton.enabled = key.length > 0 || p == TFTAIProviderCustom;
}

- (void)pasteKey {
    NSString *s = UIPasteboard.generalPasteboard.string;
    if (!s.length) { _status.text = TFTL(@"Bộ nhớ tạm đang trống. Hãy sao chép key trước.", @"Clipboard is empty. Copy the key first."); return; }
    _keyField.text = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    [self checkKey];
}

- (void)openKeyPage {
    NSDictionary *urls = @{@(TFTAIProviderOpenAI): @"https://platform.openai.com/api-keys",
                           @(TFTAIProviderGemini): @"https://aistudio.google.com/apikey",
                           @(TFTAIProviderClaude): @"https://console.anthropic.com/settings/keys",
                           @(TFTAIProviderGrok): @"https://console.x.ai"};
    NSString *u = urls[@([self shown])];
    if (u) [UIApplication.sharedApplication openURL:[NSURL URLWithString:u] options:@{} completionHandler:nil];
}

- (void)checkKey {
    [_keyField resignFirstResponder];
    TFTAIProvider p = [self shown];
    _status.textColor = UIColor.labelColor;
    _status.text = TFTL(@"Đang kiểm tra key và lấy danh sách model…", @"Checking key and listing models…");
    _checkButton.enabled = NO;
    __weak typeof(self) weakSelf = self;
    NSString *typedModel = [_modelField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (p == TFTAIProviderCustom) {
        [_baseField resignFirstResponder]; [_modelField resignFirstResponder];
        [TFTCloudAI setCustomBaseURL:_baseField.text];
        if (typedModel.length) {   // người dùng ghi sẵn tên model: dùng luôn model đó
            [TFTCloudAI setKey:_keyField.text for:p];
            [TFTCloudAI setModel:typedModel for:p];
            [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"aiModelManual_custom"];
        }
    }
    [TFTCloudAI fetchModelsFor:p key:_keyField.text completion:^(NSArray *ranked, NSString *error) {
        typeof(self) me = weakSelf;
        if (!me) return;
        me->_checkButton.enabled = YES;
        if (error && p == TFTAIProviderCustom && typedModel.length) {   // máy chủ không có danh sách model: vẫn dùng tên đã nhập
            [TFTCloudAI setProvider:p];
            me->_status.textColor = UIColor.labelColor;
            me->_status.text = [NSString stringWithFormat:TFTL(@"Máy chủ không trả danh sách model. Sẽ dùng model bạn nhập: %@. Bấm “Thử AI” để kiểm tra.", @"Server has no model list. Using your model: %@. Tap “Test AI” to check."), typedModel];
            [me refresh];
            return;
        }
        if (error) {
            me->_status.textColor = UIColor.systemRedColor;
            me->_status.text = [TFTL(@"❌ ", @"❌ ") stringByAppendingString:error];
        } else {
            [TFTCloudAI setProvider:p];
            if (p == TFTAIProviderCustom && typedModel.length) [TFTCloudAI setModel:typedModel for:p];
            me->_status.textColor = UIColor.systemGreenColor;
            me->_status.text = [NSString stringWithFormat:TFTL(@"✅ Dùng được. Tài khoản dùng được %lu model (đã ẩn model không có quyền), đang dùng: %@", @"✅ Works. %lu usable models (others hidden), using: %@"),
                                (unsigned long)ranked.count, [TFTCloudAI modelFor:p]];
        }
        [me refresh];
    }];
}

- (void)testAI {
    _status.textColor = UIColor.labelColor;
    _status.text = TFTL(@"Đang hỏi thử…", @"Asking…");
    _testButton.enabled = NO;
    NSDate *t0 = [NSDate date];
    __weak typeof(self) weakSelf = self;
    [TFTCloudAI generateSystem:TFTL(@"Bạn là huấn luyện viên Đấu Trường Chân Lý. Trả lời tiếng Việt, ngắn gọn.", @"You are a TFT coach. Answer briefly.")
                        prompt:TFTL(@"Nói 1 câu: khi nào nên lên cấp 8 trong Đấu Trường Chân Lý?", @"In one sentence: when should I level to 8 in TFT?")
                    completion:^(NSString *text, NSString *error) {
        typeof(self) me = weakSelf;
        if (!me) return;
        me->_testButton.enabled = YES;
        double secs = -[t0 timeIntervalSinceNow];
        if (error) { me->_status.textColor = UIColor.systemRedColor; me->_status.text = [@"❌ " stringByAppendingString:error]; }
        else {
            me->_status.textColor = UIColor.labelColor;
            me->_status.text = [NSString stringWithFormat:TFTL(@"✅ %@ trả lời sau %.1f giây:\n%@", @"✅ %@ answered in %.1fs:\n%@"), [TFTCloudAI modelFor:[me shown]], secs, text];
        }
        [me refresh];
    }];
}

- (void)clearKey {
    TFTAIProvider p = [self shown];
    [TFTCloudAI setKey:nil for:p];
    if (p == TFTAIProviderCustom) { [TFTCloudAI setCustomBaseURL:@""]; [NSUserDefaults.standardUserDefaults setBool:NO forKey:@"aiModelManual_custom"]; }
    [NSUserDefaults.standardUserDefaults removeObjectForKey:[@"aiModels_" stringByAppendingString:ProvKey(p)]];
    [TFTCloudAI setModel:nil for:p];
    _status.textColor = UIColor.labelColor;
    _status.text = TFTL(@"Đã xoá key.", @"Key removed.");
    [self refresh];
}

@end
