#import "tft_comp_views.h"
#import "tft_coach_screen.h"
#import "tft_lang.h"
#import <CommonCrypto/CommonDigest.h>
#import <objc/runtime.h>

#pragma mark - Image loader

static const void *kURLKey = &kURLKey;
NSString *const TFTImageLoaderDidLoadNotification = @"TFTImageLoaderDidLoadNotification";

// Icon lõi gốc là ảnh tách kênh (đỏ = hình, xanh = quầng sáng) nên hiện tím/xanh sai màu.
// Tô lại theo bậc như trong game: Bạc xanh thép, Vàng vàng kim, Kim cương ánh cầu vồng.
UIImage *TFTRecolorAugment(UIImage *raw, NSString *rarity) {
    if (!raw.CGImage) return raw;
    const int S = 96;
    uint8_t *px = calloc(S * S * 4, 1);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, S, S, 8, S * 4, cs, kCGImageAlphaPremultipliedLast);
    CGContextDrawImage(ctx, CGRectMake(0, 0, S, S), raw.CGImage);
    BOOL pri = [rarity isEqualToString:@"Prismatic"], gold = [rarity isEqualToString:@"Gold"];
    float bg[3], gl[3], top[3], bot[3];
    if (pri) { float a[] = {0.16f, 0.10f, 0.29f}, b[] = {0.69f, 0.49f, 1.0f}, c[] = {1, 1, 1}, d[] = {0.91f, 0.78f, 1.0f}; memcpy(bg, a, 12); memcpy(gl, b, 12); memcpy(top, c, 12); memcpy(bot, d, 12); }
    else if (gold) { float a[] = {0.16f, 0.14f, 0.06f}, b[] = {0.82f, 0.54f, 0.16f}, c[] = {1, 0.965f, 0.85f}, d[] = {0.95f, 0.75f, 0.35f}; memcpy(bg, a, 12); memcpy(gl, b, 12); memcpy(top, c, 12); memcpy(bot, d, 12); }
    else { float a[] = {0.09f, 0.14f, 0.23f}, b[] = {0.31f, 0.63f, 1.0f}, c[] = {0.95f, 0.97f, 1.0f}, d[] = {0.62f, 0.69f, 0.78f}; memcpy(bg, a, 12); memcpy(gl, b, 12); memcpy(top, c, 12); memcpy(bot, d, 12); }
    for (int y = 0; y < S; y++) for (int x = 0; x < S; x++) {
        uint8_t *p = px + (y * S + x) * 4;
        float al = p[3] / 255.0f;
        float r = al > 0 ? (p[0] / 255.0f) / al : 0, b = al > 0 ? (p[2] / 255.0f) / al : 0;
        r *= al; b *= al;
        float t = (float)y / S, o[3], fc[3];
        float ga = fminf(1, b * 1.1f) * 0.85f;
        for (int k = 0; k < 3; k++) { o[k] = bg[k] + (gl[k] - bg[k]) * ga; fc[k] = top[k] + (bot[k] - top[k]) * t; }
        if (pri) {   // ánh cầu vồng chéo
            float h = fmodf(0.78f + (x + y) / (2.0f * S) * 0.7f, 1.0f);
            UIColor *ic = [UIColor colorWithHue:h saturation:0.38 brightness:1 alpha:1];
            CGFloat ir, ig, ib, ia; [ic getRed:&ir green:&ig blue:&ib alpha:&ia];
            fc[0] = fc[0] * 0.45f + ir * 0.55f; fc[1] = fc[1] * 0.45f + ig * 0.55f; fc[2] = fc[2] * 0.45f + ib * 0.55f;
        }
        for (int k = 0; k < 3; k++) o[k] = o[k] + (fc[k] - o[k]) * r;
        p[0] = (uint8_t)(fminf(1, o[0]) * 255); p[1] = (uint8_t)(fminf(1, o[1]) * 255); p[2] = (uint8_t)(fminf(1, o[2]) * 255); p[3] = 255;
    }
    CGImageRef out = CGBitmapContextCreateImage(ctx);
    UIImage *img = [UIImage imageWithCGImage:out scale:2 orientation:UIImageOrientationUp];
    CGImageRelease(out); CGContextRelease(ctx); CGColorSpaceRelease(cs); free(px);
    return img;
}

// Ảnh lõi trên CDN MetaTFT: tô lại theo bậc (nếu biết bậc).
static UIImage *TFTProcessLoaded(NSString *url, UIImage *im, BOOL *cacheable) {
    if (cacheable) *cacheable = YES;
    if (![url containsString:@"/file/metatft/augments/"] || [url containsString:@"/tiers/"]) return im;
    NSString *api = url.lastPathComponent.stringByDeletingPathExtension;
    NSString *rar = [TFTMetaStore.shared augmentRarityForAPI:api];
    if (!rar.length) { if (cacheable) *cacheable = NO; rar = @"Silver"; }
    return TFTRecolorAugment(im, rar);
}

@implementation TFTImageLoader

+ (NSMutableSet *)inflight {
    static NSMutableSet *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [NSMutableSet set]; });
    return s;
}

+ (UIImage *)cachedImageForURL:(NSString *)url {
    if (!url.length) return nil;
    UIImage *hit = [[self memory] objectForKey:url];
    if (hit) return hit;
    NSData *data = [NSData dataWithContentsOfURL:[self diskURLFor:url]];
    UIImage *img = data ? [UIImage imageWithData:data] : nil;
    if (img) { BOOL ok = YES; img = TFTProcessLoaded(url, img, &ok); if (ok) [[self memory] setObject:img forKey:url]; return img; }
    @synchronized ([self inflight]) {
        if ([[self inflight] containsObject:url]) return nil;
        [[self inflight] addObject:url];
    }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148" forHTTPHeaderField:@"User-Agent"];
    [[NSURLSession.sharedSession dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        UIImage *im = d ? [UIImage imageWithData:d] : nil;
        if (im) {
            [d writeToURL:[self diskURLFor:url] atomically:YES];
            BOOL ok = YES; im = TFTProcessLoaded(url, im, &ok);
            if (ok) [[self memory] setObject:im forKey:url];
            dispatch_async(dispatch_get_main_queue(), ^{
                [NSNotificationCenter.defaultCenter postNotificationName:TFTImageLoaderDidLoadNotification object:url];
            });
        }
        @synchronized ([self inflight]) { [[self inflight] removeObject:url]; }
    }] resume];
    return nil;
}

+ (NSCache *)memory {
    static NSCache *c;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [NSCache new]; c.countLimit = 400; });
    return c;
}

+ (NSURL *)diskURLFor:(NSString *)url {
    unsigned char md[CC_SHA1_DIGEST_LENGTH];
    NSData *d = [url dataUsingEncoding:NSUTF8StringEncoding];
    CC_SHA1(d.bytes, (CC_LONG)d.length, md);
    NSMutableString *hex = [NSMutableString string];
    for (int i = 0; i < CC_SHA1_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", md[i]];
    NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *dir = [caches URLByAppendingPathComponent:@"tft_images" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir URLByAppendingPathComponent:hex];
}

+ (void)loadURL:(NSString *)url into:(UIImageView *)iv {
    objc_setAssociatedObject(iv, kURLKey, url, OBJC_ASSOCIATION_COPY_NONATOMIC);
    iv.image = nil;
    if (!url.length) return;
    UIImage *hit = [[self memory] objectForKey:url];
    if (hit) { iv.image = hit; return; }
    __weak UIImageView *weakIV = iv;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSURL *disk = [self diskURLFor:url];
        NSData *data = [NSData dataWithContentsOfURL:disk];
        UIImage *img = data ? [UIImage imageWithData:data] : nil;
        void (^apply)(UIImage *) = ^(UIImage *im0) {
            if (!im0) return;
            BOOL ok = YES;
            UIImage *im = TFTProcessLoaded(url, im0, &ok);
            if (ok) [[self memory] setObject:im forKey:url];
            dispatch_async(dispatch_get_main_queue(), ^{
                UIImageView *v = weakIV;
                if (v && [objc_getAssociatedObject(v, kURLKey) isEqualToString:url]) v.image = im;
            });
        };
        if (img) { apply(img); return; }
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
        [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148" forHTTPHeaderField:@"User-Agent"];
        [req setValue:@"image/png,image/jpeg,image/webp,*/*" forHTTPHeaderField:@"Accept"];
        [[NSURLSession.sharedSession dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
            (void)r; (void)e;
            UIImage *im = d ? [UIImage imageWithData:d] : nil;
            if (im) [d writeToURL:disk atomically:YES];
            apply(im);
        }] resume];
    });
}
@end

#pragma mark - Colors


static UIColor *Shade(UIColor *c, CGFloat delta) {
    CGFloat h, sa, b, a;
    if (![c getHue:&h saturation:&sa brightness:&b alpha:&a]) return c;
    return [UIColor colorWithHue:h saturation:MAX(0, MIN(1, sa - delta * 0.3)) brightness:MAX(0, MIN(1, b + delta)) alpha:a];
}

// Bộ biểu tượng vẽ tay (không dùng icon hệ thống): vẽ màu trắng vào ô r theo tên kiểu SF.
static void TFTDrawGlyph(NSString *name, CGRect r, UIColor *col) {
    NSString *n = name.lowercaseString;
    CGFloat X = r.origin.x, Y = r.origin.y, W = r.size.width;
    CGPoint (^P)(CGFloat, CGFloat) = ^CGPoint(CGFloat x, CGFloat y) { return CGPointMake(X + x * W, Y + y * W); };
    CGFloat lw = MAX(1.4, W * 0.11);
    [col setStroke]; [col setFill];
    UIBezierPath *b = [UIBezierPath bezierPath];
    b.lineWidth = lw; b.lineCapStyle = kCGLineCapRound; b.lineJoinStyle = kCGLineJoinRound;
    void (^line)(CGFloat, CGFloat, CGFloat, CGFloat) = ^(CGFloat a, CGFloat c, CGFloat d, CGFloat e) { [b moveToPoint:P(a, c)]; [b addLineToPoint:P(d, e)]; };
    UIBezierPath *(^rrect)(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat) = ^UIBezierPath *(CGFloat x, CGFloat y, CGFloat w, CGFloat h, CGFloat rad) {
        UIBezierPath *q = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(X + x * W, Y + y * W, w * W, h * W) cornerRadius:rad * W];
        q.lineWidth = lw; q.lineJoinStyle = kCGLineJoinRound; return q;
    };
    UIBezierPath *(^star)(CGFloat, CGFloat, CGFloat) = ^UIBezierPath *(CGFloat cx, CGFloat cy, CGFloat R) {
        UIBezierPath *q = [UIBezierPath bezierPath];
        for (int k = 0; k < 8; k++) {
            CGFloat a = (CGFloat)(-M_PI_2 + k * M_PI / 4), rr = (k % 2 == 0) ? R : R * 0.32;
            CGPoint pt = P(cx + rr * cos(a), cy + rr * sin(a));
            if (k == 0) [q moveToPoint:pt]; else [q addLineToPoint:pt];
        }
        [q closePath]; return q;
    };
    void (^text)(NSString *, CGFloat) = ^(NSString *t, CGFloat scale) {
        UIFont *f = [UIFont systemFontOfSize:W * scale weight:UIFontWeightHeavy];
        UIFontDescriptor *d = [f.fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignRounded];
        if (d) f = [UIFont fontWithDescriptor:d size:W * scale];
        NSDictionary *at = @{NSFontAttributeName: f, NSForegroundColorAttributeName: col};
        CGSize ts = [t sizeWithAttributes:at];
        [t drawAtPoint:CGPointMake(X + (W - ts.width) / 2, Y + (W - ts.height) / 2) withAttributes:at];
    };
    BOOL (^has)(NSString *) = ^BOOL(NSString *k) { return [n containsString:k]; };

    if (has(@"sparkle") || has(@"wand")) {
        [star(0.46, 0.54, 0.44) fill];
        if (has(@"sparkles") || has(@"wand")) [star(0.84, 0.16, 0.16) fill];
    } else if (has(@"checkmark.seal") || has(@"seal")) {
        UIBezierPath *c = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(X + 0.06 * W, Y + 0.06 * W, 0.88 * W, 0.88 * W)]; c.lineWidth = lw; [c stroke];
        line(0.3, 0.52, 0.45, 0.66); [b addLineToPoint:P(0.72, 0.36)]; [b stroke];
    } else if (has(@"checkmark")) {
        line(0.14, 0.52, 0.4, 0.78); [b addLineToPoint:P(0.88, 0.24)]; b.lineWidth = lw * 1.2; [b stroke];
    } else if (has(@"xmark")) {
        line(0.2, 0.2, 0.8, 0.8); line(0.8, 0.2, 0.2, 0.8); b.lineWidth = lw * 1.15; [b stroke];
    } else if (has(@"plus")) {
        line(0.5, 0.14, 0.5, 0.86); line(0.14, 0.5, 0.86, 0.5); b.lineWidth = lw * 1.15; [b stroke];
    } else if (has(@"trash")) {
        line(0.12, 0.24, 0.88, 0.24); line(0.38, 0.24, 0.42, 0.1); [b addLineToPoint:P(0.58, 0.1)]; [b addLineToPoint:P(0.62, 0.24)];
        [b moveToPoint:P(0.2, 0.3)]; [b addLineToPoint:P(0.27, 0.9)]; [b addLineToPoint:P(0.73, 0.9)]; [b addLineToPoint:P(0.8, 0.3)];
        line(0.42, 0.42, 0.42, 0.76); line(0.58, 0.42, 0.58, 0.76); [b stroke];
    } else if (has(@"pencil")) {
        line(0.2, 0.8, 0.28, 0.58); [b addLineToPoint:P(0.7, 0.16)]; [b addLineToPoint:P(0.84, 0.3)]; [b addLineToPoint:P(0.42, 0.72)];
        [b closePath]; line(0.6, 0.26, 0.74, 0.4); [b stroke];
    } else if (has(@"lock")) {
        [rrect(0.18, 0.44, 0.64, 0.46, 0.1) fill];
        UIBezierPath *sh = [UIBezierPath bezierPath]; sh.lineWidth = lw; sh.lineCapStyle = kCGLineCapRound;
        CGFloat ox = has(@"open") ? 0.2 : 0;
        [sh moveToPoint:P(0.3 + ox, 0.44)]; [sh addLineToPoint:P(0.3 + ox, 0.3)];
        [sh addArcWithCenter:P(0.5 + ox, 0.3) radius:0.2 * W startAngle:M_PI endAngle:0 clockwise:YES];
        if (!has(@"open")) [sh addLineToPoint:P(0.7, 0.44)];
        [sh stroke];
    } else if (has(@"clipboard")) {
        [rrect(0.18, 0.16, 0.64, 0.76, 0.1) stroke]; [rrect(0.34, 0.08, 0.32, 0.16, 0.05) fill];
        line(0.32, 0.46, 0.68, 0.46); line(0.32, 0.64, 0.58, 0.64); [b stroke];
    } else if (has(@"doc.on.doc") || has(@"rectangle.on.rectangle")) {
        [rrect(0.1, 0.26, 0.56, 0.64, 0.1) stroke]; [rrect(0.34, 0.08, 0.56, 0.64, 0.1) fill];
    } else if (has(@"doc") || has(@"book")) {
        [rrect(0.18, 0.08, 0.64, 0.84, 0.1) stroke];
        line(0.32, 0.34, 0.68, 0.34); line(0.32, 0.52, 0.68, 0.52); line(0.32, 0.7, 0.56, 0.7); [b stroke];
    } else if (has(@"info")) {
        text(@"i", 0.9);
    } else if (has(@"questionmark")) {
        text(@"?", 0.9);
    } else if (has(@"exclamationmark")) {
        text(@"!", 0.92);
    } else if (has(@"dollarsign")) {
        text(@"$", 0.86);
    } else if (has(@"curlybraces")) {
        text(@"{ }", 0.62);
    } else if (has(@"radiowaves")) {
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(X + 0.38 * W, Y + 0.38 * W, 0.24 * W, 0.24 * W)] fill];
        UIBezierPath *w = [UIBezierPath bezierPath]; w.lineWidth = lw; w.lineCapStyle = kCGLineCapRound;
        for (int side = 0; side < 2; side++) for (int k = 1; k <= 2; k++) {
            CGFloat rad = (0.16 + k * 0.14) * W;
            CGFloat a0 = side == 0 ? M_PI * 0.75 : -M_PI * 0.25, a1 = side == 0 ? M_PI * 1.25 : M_PI * 0.25;
            [w moveToPoint:CGPointMake(P(0.5, 0.5).x + rad * cos(a0), P(0.5, 0.5).y + rad * sin(a0))];
            [w addArcWithCenter:P(0.5, 0.5) radius:rad startAngle:a0 endAngle:a1 clockwise:YES];
        }
        [w stroke];
    } else if (has(@"arrow.down")) {
        line(0.5, 0.08, 0.5, 0.62); line(0.28, 0.42, 0.5, 0.64); [b addLineToPoint:P(0.72, 0.42)];
        line(0.14, 0.7, 0.14, 0.88); [b addLineToPoint:P(0.86, 0.88)]; [b addLineToPoint:P(0.86, 0.7)]; [b stroke];
    } else if (has(@"arrow.up.right")) {
        line(0.22, 0.78, 0.78, 0.22); line(0.4, 0.22, 0.78, 0.22); [b addLineToPoint:P(0.78, 0.6)]; [b stroke];
    } else if (has(@"arrow.up")) {
        line(0.5, 0.88, 0.5, 0.14); line(0.24, 0.4, 0.5, 0.14); [b addLineToPoint:P(0.76, 0.4)]; [b stroke];
    } else if (has(@"arrow") || has(@"circlepath")) {
        UIBezierPath *a = [UIBezierPath bezierPath]; a.lineWidth = lw; a.lineCapStyle = kCGLineCapRound;
        [a addArcWithCenter:P(0.5, 0.52) radius:0.34 * W startAngle:-M_PI * 0.3 endAngle:M_PI * 1.35 clockwise:YES]; [a stroke];
        UIBezierPath *h = [UIBezierPath bezierPath];
        CGPoint tip = CGPointMake(P(0.5, 0.52).x + 0.34 * W * cos(-M_PI * 0.3), P(0.5, 0.52).y + 0.34 * W * sin(-M_PI * 0.3));
        [h moveToPoint:CGPointMake(tip.x + 0.16 * W, tip.y - 0.02 * W)]; [h addLineToPoint:CGPointMake(tip.x - 0.04 * W, tip.y - 0.2 * W)];
        [h addLineToPoint:CGPointMake(tip.x - 0.06 * W, tip.y + 0.08 * W)]; [h closePath]; [h fill];
    } else if (has(@"chart.bar") || has(@"timeline")) {
        [rrect(0.12, 0.5, 0.18, 0.38, 0.05) fill]; [rrect(0.41, 0.28, 0.18, 0.6, 0.05) fill]; [rrect(0.7, 0.1, 0.18, 0.78, 0.05) fill];
    } else if (has(@"brain") || has(@"cpu")) {
        [rrect(0.24, 0.24, 0.52, 0.52, 0.1) stroke]; [rrect(0.38, 0.38, 0.24, 0.24, 0.04) fill];
        for (int k = 0; k < 3; k++) { CGFloat t = 0.34 + k * 0.16; line(t, 0.08, t, 0.22); line(t, 0.78, t, 0.92); line(0.08, t, 0.22, t); line(0.78, t, 0.92, t); }
        [b stroke];
    } else if (has(@"stop")) {
        [rrect(0.2, 0.2, 0.6, 0.6, 0.12) fill];
    } else if (has(@"hexagongrid") || has(@"hexagon")) {
        for (NSArray *c in @[@[@0.3, @0.32], @[@0.7, @0.32], @[@0.5, @0.68]]) {
            UIBezierPath *h = [UIBezierPath bezierPath];
            for (int k = 0; k < 6; k++) { CGFloat a = (CGFloat)(-M_PI_2 + k * M_PI / 3); CGPoint pt = P([c[0] doubleValue] + 0.19 * cos(a), [c[1] doubleValue] + 0.19 * sin(a)); if (k == 0) [h moveToPoint:pt]; else [h addLineToPoint:pt]; }
            [h closePath]; [h fill];
        }
    } else if (has(@"grid")) {
        [rrect(0.12, 0.12, 0.33, 0.33, 0.08) fill]; [rrect(0.55, 0.12, 0.33, 0.33, 0.08) fill];
        [rrect(0.12, 0.55, 0.33, 0.33, 0.08) fill]; [rrect(0.55, 0.55, 0.33, 0.33, 0.08) fill];
    } else if (has(@"person")) {
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(X + 0.32 * W, Y + 0.1 * W, 0.36 * W, 0.36 * W)] fill];
        UIBezierPath *sh = [UIBezierPath bezierPath];
        [sh moveToPoint:P(0.12, 0.92)]; [sh addCurveToPoint:P(0.88, 0.92) controlPoint1:P(0.14, 0.5) controlPoint2:P(0.86, 0.5)]; [sh closePath]; [sh fill];
        if (has(@"checkmark")) { UIBezierPath *c = [UIBezierPath bezierPath]; c.lineWidth = lw; [c moveToPoint:P(0.62, 0.7)]; [c addLineToPoint:P(0.72, 0.8)]; [c addLineToPoint:P(0.92, 0.58)]; [c stroke]; }
    } else if (has(@"list")) {
        for (int k = 0; k < 3; k++) { CGFloat y = 0.24 + k * 0.26; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(X + 0.1 * W, Y + (y - 0.07) * W, 0.14 * W, 0.14 * W)] fill]; line(0.38, y, 0.9, y); }
        [b stroke];
    } else if (has(@"key")) {
        UIBezierPath *c = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(X + 0.08 * W, Y + 0.3 * W, 0.4 * W, 0.4 * W)]; c.lineWidth = lw; [c stroke];
        line(0.48, 0.5, 0.92, 0.5); line(0.78, 0.5, 0.78, 0.68); line(0.9, 0.5, 0.9, 0.64); [b stroke];
    } else if (has(@"bolt")) {
        [b moveToPoint:P(0.58, 0.06)]; [b addLineToPoint:P(0.2, 0.56)]; [b addLineToPoint:P(0.46, 0.56)]; [b addLineToPoint:P(0.4, 0.94)];
        [b addLineToPoint:P(0.8, 0.42)]; [b addLineToPoint:P(0.54, 0.42)]; [b closePath]; [b fill];
    } else if (has(@"shield")) {
        [b moveToPoint:P(0.5, 0.08)]; [b addLineToPoint:P(0.86, 0.2)]; [b addCurveToPoint:P(0.5, 0.94) controlPoint1:P(0.86, 0.6) controlPoint2:P(0.66, 0.82)];
        [b addCurveToPoint:P(0.14, 0.2) controlPoint1:P(0.34, 0.82) controlPoint2:P(0.14, 0.6)]; [b closePath]; [b fill];
    } else if (has(@"scope")) {
        UIBezierPath *c = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(X + 0.18 * W, Y + 0.18 * W, 0.64 * W, 0.64 * W)]; c.lineWidth = lw; [c stroke];
        line(0.5, 0.04, 0.5, 0.3); line(0.5, 0.7, 0.5, 0.96); line(0.04, 0.5, 0.3, 0.5); line(0.7, 0.5, 0.96, 0.5); [b stroke];
    } else if (has(@"portrait") || has(@"arrow.right")) {
        [rrect(0.1, 0.1, 0.44, 0.8, 0.08) stroke]; line(0.42, 0.5, 0.92, 0.5); line(0.74, 0.32, 0.92, 0.5); [b addLineToPoint:P(0.74, 0.68)]; [b stroke];
    } else if (has(@"cart")) {
        line(0.06, 0.16, 0.2, 0.16); [b addLineToPoint:P(0.3, 0.64)]; [b addLineToPoint:P(0.82, 0.64)]; [b addLineToPoint:P(0.9, 0.3)]; [b addLineToPoint:P(0.24, 0.3)]; [b stroke];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(X + 0.28 * W, Y + 0.74 * W, 0.16 * W, 0.16 * W)] fill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(X + 0.68 * W, Y + 0.74 * W, 0.16 * W, 0.16 * W)] fill];
    } else if (has(@"tag")) {
        [b moveToPoint:P(0.1, 0.1)]; [b addLineToPoint:P(0.5, 0.1)]; [b addLineToPoint:P(0.92, 0.52)]; [b addLineToPoint:P(0.52, 0.92)]; [b addLineToPoint:P(0.1, 0.5)]; [b closePath]; [b stroke];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(X + 0.24 * W, Y + 0.24 * W, 0.14 * W, 0.14 * W)] fill];
    } else if (has(@"clock")) {
        UIBezierPath *c = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(X + 0.1 * W, Y + 0.1 * W, 0.8 * W, 0.8 * W)]; c.lineWidth = lw; [c stroke];
        line(0.5, 0.26, 0.5, 0.5); [b addLineToPoint:P(0.68, 0.6)]; [b stroke];
    } else if (has(@"crown")) {
        [b moveToPoint:P(0.1, 0.8)]; [b addLineToPoint:P(0.1, 0.3)]; [b addLineToPoint:P(0.32, 0.52)]; [b addLineToPoint:P(0.5, 0.18)];
        [b addLineToPoint:P(0.68, 0.52)]; [b addLineToPoint:P(0.9, 0.3)]; [b addLineToPoint:P(0.9, 0.8)]; [b closePath]; [b fill];
    } else if (has(@"pin")) {
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(X + 0.26 * W, Y + 0.08 * W, 0.48 * W, 0.48 * W)] fill]; line(0.5, 0.5, 0.5, 0.94); [b stroke];
    } else if (has(@"forward")) {
        [b moveToPoint:P(0.1, 0.2)]; [b addLineToPoint:P(0.5, 0.5)]; [b addLineToPoint:P(0.1, 0.8)]; [b closePath];
        [b moveToPoint:P(0.46, 0.2)]; [b addLineToPoint:P(0.86, 0.5)]; [b addLineToPoint:P(0.46, 0.8)]; [b closePath]; [b fill];
    } else if (has(@"bell")) {
        [b moveToPoint:P(0.14, 0.74)]; [b addLineToPoint:P(0.86, 0.74)]; [b addLineToPoint:P(0.76, 0.6)];
        [b addCurveToPoint:P(0.24, 0.6) controlPoint1:P(0.8, 0.06) controlPoint2:P(0.2, 0.06)]; [b closePath]; [b fill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(X + 0.4 * W, Y + 0.76 * W, 0.2 * W, 0.16 * W)] fill];
        if (has(@"slash")) { UIBezierPath *sl = [UIBezierPath bezierPath]; sl.lineWidth = lw; sl.lineCapStyle = kCGLineCapRound; [sl moveToPoint:P(0.1, 0.1)]; [sl addLineToPoint:P(0.9, 0.9)]; [sl stroke]; }
    } else if (has(@"hammer")) {
        [rrect(0.16, 0.12, 0.6, 0.24, 0.06) fill]; line(0.48, 0.36, 0.48, 0.92); b.lineWidth = lw * 1.3; [b stroke];
    } else if (has(@"chevron.right")) {
        line(0.36, 0.16, 0.7, 0.5); [b addLineToPoint:P(0.36, 0.84)]; b.lineWidth = lw * 1.2; [b stroke];
    } else if (has(@"circle")) {
        UIBezierPath *c = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(X + 0.16 * W, Y + 0.16 * W, 0.68 * W, 0.68 * W)]; c.lineWidth = lw; [c stroke];
    } else {   // mặc định: lục giác + chấm (kiểu biểu tượng app)
        UIBezierPath *h = [UIBezierPath bezierPath]; h.lineWidth = lw; h.lineJoinStyle = kCGLineJoinRound;
        for (int k = 0; k < 6; k++) { CGFloat a = (CGFloat)(-M_PI_2 + k * M_PI / 3); CGPoint pt = P(0.5 + 0.42 * cos(a), 0.5 + 0.42 * sin(a)); if (k == 0) [h moveToPoint:pt]; else [h addLineToPoint:pt]; }
        [h closePath]; [h stroke];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(X + 0.38 * W, Y + 0.38 * W, 0.24 * W, 0.24 * W)] fill];
    }
}

UIImage *TFTBadgeIcon(NSString *symbol, UIColor *color, CGFloat size) {
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; });
    NSString *key = [NSString stringWithFormat:@"%@|%@|%.0f", symbol, color.description, size];
    UIImage *hit = [cache objectForKey:key];
    if (hit) return hit;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(size, size)];
    UIImage *img = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGRect rect = CGRectMake(0, 0, size, size);
        UIBezierPath *sq = [UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:size * 0.3];
        CGContextSaveGState(ctx.CGContext);
        [sq addClip];
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        NSArray *cols = @[(id)Shade(color, 0.16).CGColor, (id)Shade(color, -0.12).CGColor];
        CGGradientRef g = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)cols, NULL);
        CGContextDrawLinearGradient(ctx.CGContext, g, CGPointMake(0, 0), CGPointMake(size * 0.3, size), 0);
        CGGradientRelease(g);
        CGColorSpaceRelease(cs);
        [[UIColor colorWithWhite:1 alpha:0.16] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(-size * 0.3, -size * 0.75, size * 1.6, size * 1.15)] fill];
        CGContextRestoreGState(ctx.CGContext);
        CGFloat gw = size * 0.56;
        TFTDrawGlyph(symbol, CGRectMake((size - gw) / 2, (size - gw) / 2, gw, gw), UIColor.whiteColor);
    }];
    img = [img imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    [cache setObject:img forKey:key];
    return img;
}

UIImage *TFTGlyph(NSString *symbol, UIColor *color, CGFloat pointSize) {
    CGFloat S = ceil(pointSize * 1.2);
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(S, S)];
    UIImage *img = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) { (void)ctx; TFTDrawGlyph(symbol, CGRectMake(0, 0, S, S), color); }];
    return [img imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

NSAttributedString *TFTRichText(NSString *text, UIFont *font, UIColor *color) {
    static NSArray *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIColor *gold = [UIColor colorWithRed:0.98 green:0.80 blue:0.35 alpha:1];
        UIColor *blue = [UIColor colorWithRed:0.45 green:0.72 blue:1.0 alpha:1];
        UIColor *orange = [UIColor colorWithRed:1.0 green:0.58 blue:0.34 alpha:1];
        UIColor *red = [UIColor colorWithRed:1.0 green:0.42 blue:0.42 alpha:1];
        UIColor *green = [UIColor colorWithRed:0.38 green:0.86 blue:0.56 alpha:1];
        UIColor *violet = [UIColor colorWithRed:0.72 green:0.58 blue:1.0 alpha:1];
        UIColor *teal = [UIColor colorWithRed:0.35 green:0.85 blue:0.85 alpha:1];
        UIColor *grey = [UIColor colorWithWhite:0.7 alpha:1];
        map = @[
            @[@"⚠️", @"exclamationmark.triangle.fill", red], @[@"⚠", @"exclamationmark.triangle.fill", red],
            @[@"💰", @"dollarsign.circle.fill", gold], @[@"⬆️", @"arrow.up.circle.fill", blue], @[@"⬆", @"arrow.up.circle.fill", blue],
            @[@"🔥", @"arrow.triangle.2.circlepath.circle.fill", orange], @[@"🎯", @"scope", orange],
            @[@"🛒", @"cart.fill", green], @[@"💸", @"tag.fill", red], @[@"🔄", @"arrow.left.arrow.right.circle.fill", teal],
            @[@"🎒", @"shield.lefthalf.filled", teal], @[@"ℹ️", @"info.circle.fill", grey], @[@"ℹ", @"info.circle.fill", grey],
            @[@"⏱", @"clock.fill", blue], @[@"🧩", @"square.grid.2x2.fill", gold], @[@"➕", @"plus.circle.fill", green],
            @[@"🛡", @"shield.fill", teal], @[@"⚔️", @"bolt.fill", orange], @[@"⚔", @"bolt.fill", orange],
            @[@"👑", @"crown.fill", gold], @[@"🧱", @"shield.lefthalf.filled", teal], @[@"🎠", @"circle.hexagongrid.fill", orange],
            @[@"✨", @"sparkle", violet], @[@"⏭", @"forward.end.fill", blue], @[@"📌", @"pin.fill", violet],
            @[@"🤖", @"cpu", violet], @[@"🚀", @"arrow.up.right.circle.fill", blue],
        ];
    });
    NSMutableAttributedString *out = [[NSMutableAttributedString alloc] initWithString:text ?: @""
                                                                            attributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: color}];
    for (NSArray *e in map) {
        NSString *emo = e[0];
        NSRange r;
        while ((r = [out.string rangeOfString:emo]).location != NSNotFound) {
            NSRange full = r;
            if (NSMaxRange(full) < out.length && [out.string characterAtIndex:NSMaxRange(full)] == 0xFE0F) full.length += 1;
            NSTextAttachment *att = [NSTextAttachment new];
            // Icon dạng huy hiệu: ô bo góc gradient + biểu tượng trắng (đẹp hơn icon phẳng mặc định).
            UIImage *g = TFTBadgeIcon(e[1], e[2], ceil(font.pointSize * 1.15) * 2) ?: TFTGlyph(e[1], e[2], font.pointSize * 0.9);
            att.image = g;
            CGFloat h = font.pointSize * 1.12;
            CGFloat w = g.size.height > 0 ? g.size.width * h / g.size.height : h;
            att.bounds = CGRectMake(0, (font.capHeight - h) / 2.0, w, h);
            [out replaceCharactersInRange:full withAttributedString:[NSAttributedString attributedStringWithAttachment:att]];
        }
    }
    return out;
}

@interface TFTPressTarget : NSObject
@end
@implementation TFTPressTarget
+ (instancetype)shared { static TFTPressTarget *t; static dispatch_once_t o; dispatch_once(&o, ^{ t = [TFTPressTarget new]; }); return t; }
- (void)down:(UIControl *)c {
    [UIView animateWithDuration:0.12 delay:0 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{ c.transform = CGAffineTransformMakeScale(0.95, 0.95); c.alpha = 0.85; } completion:nil];
}
- (void)up:(UIControl *)c {
    [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.45 initialSpringVelocity:0.8
                        options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{ c.transform = CGAffineTransformIdentity; c.alpha = 1; } completion:nil];
    if (@available(iOS 13.0, *)) [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleSoft] impactOccurred];
}
@end

void TFTAddPressAnimation(UIControl *control) {
    TFTPressTarget *t = [TFTPressTarget shared];
    [control addTarget:t action:@selector(down:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [control addTarget:t action:@selector(up:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
}

UIFont *TFTRoundedFont(CGFloat size, UIFontWeight weight) {
    // Open Sans (đóng gói trong app), thiếu thì dùng font hệ thống.
    NSString *name = weight >= UIFontWeightHeavy ? @"OpenSans-ExtraBold"
                   : weight >= UIFontWeightBold ? @"OpenSans-Bold"
                   : weight >= UIFontWeightMedium ? @"OpenSans-SemiBold"
                   : @"OpenSans-Regular";
    UIFont *f = [UIFont fontWithName:name size:size];
    return f ?: [UIFont systemFontOfSize:size weight:weight];
}

UIColor *TFTCostColor(NSInteger cost) {
    switch (cost) {
        case 1: return [UIColor colorWithRed:0.62 green:0.65 blue:0.70 alpha:1];
        case 2: return [UIColor colorWithRed:0.20 green:0.78 blue:0.42 alpha:1];
        case 3: return [UIColor colorWithRed:0.22 green:0.56 blue:0.98 alpha:1];
        case 4: return [UIColor colorWithRed:0.74 green:0.36 blue:0.96 alpha:1];
        case 5: return [UIColor colorWithRed:0.98 green:0.74 blue:0.20 alpha:1];
        case 6: case 7: case 8: return [UIColor colorWithRed:1.0 green:0.38 blue:0.55 alpha:1];   // tướng đặc biệt / mở khoá
        default: return [UIColor colorWithWhite:0.5 alpha:1];
    }
}

UIColor *TFTTierColor(NSString *t) {
    if ([t isEqualToString:@"S"]) return [UIColor colorWithRed:0.95 green:0.33 blue:0.33 alpha:1];
    if ([t isEqualToString:@"A"]) return [UIColor colorWithRed:0.98 green:0.60 blue:0.20 alpha:1];
    if ([t isEqualToString:@"B"]) return [UIColor colorWithRed:0.96 green:0.80 blue:0.25 alpha:1];
    if ([t isEqualToString:@"C"]) return [UIColor colorWithRed:0.45 green:0.75 blue:0.45 alpha:1];
    return UIColor.systemGrayColor;
}

#pragma mark - Unit tile

@interface TFTUnitTile : UIView
- (instancetype)initWithUnit:(TFTMetaUnit *)u side:(CGFloat)side fontSize:(CGFloat)fs;
@property (nonatomic, strong) UIImageView *portrait;
+ (CGSize)sizeForSide:(CGFloat)side fontSize:(CGFloat)fs;
@end

@implementation TFTUnitTile

+ (CGSize)sizeForSide:(CGFloat)side fontSize:(CGFloat)fs {
    (void)fs;
    CGFloat itemSide = floor((side - 4) / 3.0);
    return CGSizeMake(side, 7 + side + 4 + itemSide);
}

// Ô tướng gọn kiểu lolchess: sao trên đỉnh, tên nằm trong ảnh, 3 món đồ ngay dưới.
- (instancetype)initWithUnit:(TFTMetaUnit *)u side:(CGFloat)side fontSize:(CGFloat)fs {
    CGSize sz = [TFTUnitTile sizeForSide:side fontSize:fs];
    if ((self = [super initWithFrame:CGRectMake(0, 0, sz.width, sz.height)])) {
        UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(0, 7, side, side)];
        iv.contentMode = UIViewContentModeScaleAspectFill;
        iv.clipsToBounds = YES;
        iv.layer.cornerRadius = side * 0.18;
        iv.layer.cornerCurve = kCACornerCurveContinuous;
        iv.layer.borderWidth = 2;
        iv.layer.borderColor = TFTCostColor(u.cost).CGColor;
        iv.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1];
        [TFTImageLoader loadURL:u.imageURL into:iv];
        [self addSubview:iv];
        _portrait = iv;

        // tên trên dải tối mờ ở đáy ảnh
        CGFloat bandH = MAX(14, side * 0.28);
        CAGradientLayer *shade = [CAGradientLayer layer];
        shade.frame = CGRectMake(0, side - bandH * 1.4, side, bandH * 1.4);
        shade.colors = @[(id)[UIColor colorWithWhite:0 alpha:0].CGColor, (id)[UIColor colorWithWhite:0 alpha:0.78].CGColor];
        [iv.layer addSublayer:shade];
        UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(2, side - bandH, side - 4, bandH - 1)];
        name.text = u.name;
        name.font = TFTRoundedFont(MAX(9, MIN(13, side * 0.2)), UIFontWeightBold);
        name.textColor = UIColor.whiteColor;
        name.textAlignment = NSTextAlignmentCenter;
        name.adjustsFontSizeToFitWidth = YES;
        name.minimumScaleFactor = 0.6;
        [iv addSubview:name];

        if (u.star >= 2) {
            NSMutableString *st = [NSMutableString string];
            for (NSInteger i = 0; i < MIN(u.star, 4); i++) [st appendString:@"★"];
            UILabel *stars = [UILabel new];
            stars.text = st;
            stars.font = TFTRoundedFont(9, UIFontWeightHeavy);
            stars.textColor = u.star >= 3 ? [UIColor colorWithRed:1 green:0.84 blue:0.3 alpha:1] : [UIColor colorWithWhite:0.92 alpha:1];
            stars.textAlignment = NSTextAlignmentCenter;
            stars.backgroundColor = [UIColor colorWithRed:0.08 green:0.09 blue:0.13 alpha:0.95];
            stars.layer.cornerRadius = 6;
            stars.layer.borderWidth = 1;
            stars.layer.borderColor = TFTCostColor(u.cost).CGColor;
            stars.clipsToBounds = YES;
            CGFloat sw = 8 + 9 * st.length;
            stars.frame = CGRectMake((side - sw) / 2, 0, sw, 13);
            [self addSubview:stars];
        }

        CGFloat itemSide = floor((side - 4) / 3.0);
        CGFloat y = 7 + side + 4;
        NSUInteger n = MIN(u.items.count, 3);
        CGFloat x0 = (side - n * itemSide - (n > 0 ? (n - 1) * 2 : 0)) / 2.0;
        for (NSUInteger i = 0; i < n; i++) {
            UIImageView *it = [[UIImageView alloc] initWithFrame:CGRectMake(x0 + i * (itemSide + 2), y, itemSide, itemSide)];
            it.contentMode = UIViewContentModeScaleAspectFill;
            it.clipsToBounds = YES;
            it.layer.cornerRadius = 4;
            it.layer.cornerCurve = kCACornerCurveContinuous;
            it.backgroundColor = [UIColor colorWithWhite:0.22 alpha:1];
            [TFTImageLoader loadURL:u.items[i].imageURL into:it];
            [self addSubview:it];
        }
        if (u.unlock.length) {
            UIImageView *lock = [[UIImageView alloc] initWithImage:TFTBadgeIcon(@"lock.fill", [UIColor colorWithRed:0.95 green:0.7 blue:0.25 alpha:1], MAX(12, side * 0.3))];
            lock.contentMode = UIViewContentModeScaleAspectFit;
            CGFloat ls = MAX(12, side * 0.3);
            lock.frame = CGRectMake(side - ls - 1, 8, ls, ls);
            lock.layer.cornerRadius = ls / 2;
            lock.clipsToBounds = YES;
            [self addSubview:lock];
        }
        self.isAccessibilityElement = YES;
        self.accessibilityLabel = u.name;
    }
    return self;
}
@end

#pragma mark - Units grid

@implementation TFTUnitsGridView {
    CGFloat _laidOutWidth;
    NSLayoutConstraint *_h;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _fontSize = 13;
        _maxSide = 68;
        _h = [self.heightAnchor constraintEqualToConstant:10];
        _h.priority = UILayoutPriorityDefaultHigh + 1;
        _h.active = YES;
    }
    return self;
}

- (void)setUnits:(NSArray<TFTMetaUnit *> *)units { _units = [units copy]; _laidOutWidth = 0; [self setNeedsLayout]; }
- (void)setFontSize:(CGFloat)f { _fontSize = f; _laidOutWidth = 0; [self setNeedsLayout]; }
- (void)setHighlightNames:(NSSet<NSString *> *)h { _highlightNames = [h copy]; _laidOutWidth = 0; [self setNeedsLayout]; }

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    if (w <= 0 || w == _laidOutWidth) return;
    _laidOutWidth = w;
    for (UIView *v in self.subviews) [v removeFromSuperview];
    NSUInteger n = _units.count;
    if (!n) { _h.constant = 0; return; }
    CGFloat gap = 6;
    NSUInteger perRow = n <= 5 ? n : (NSUInteger)ceil(n / 2.0);
    CGFloat side = MIN(_maxSide, floor((w - gap * (perRow - 1)) / perRow));
    if (side < 44) { side = 44; perRow = MAX(1, (NSUInteger)floor((w + gap) / (side + gap))); }
    CGSize tile = [TFTUnitTile sizeForSide:side fontSize:_fontSize];
    NSUInteger rows = (n + perRow - 1) / perRow;
    for (NSUInteger i = 0; i < n; i++) {
        NSUInteger r = i / perRow, c = i % perRow;
        NSUInteger inRow = MIN(perRow, n - r * perRow);
        CGFloat rowW = inRow * tile.width + (inRow - 1) * gap;
        TFTUnitTile *t = [[TFTUnitTile alloc] initWithUnit:_units[i] side:side fontSize:_fontSize];
        t.frame = CGRectMake((w - rowW) / 2.0 + c * (tile.width + gap), r * (tile.height + 10), tile.width, tile.height);
        if ([_highlightNames containsObject:_units[i].name]) {
            t.portrait.layer.shadowColor = UIColor.systemGreenColor.CGColor;
            UILabel *badge = [[UILabel alloc] initWithFrame:CGRectMake(side - 18, 12, 18, 16)];
            badge.text = @"+";
            badge.textAlignment = NSTextAlignmentCenter;
            badge.font = TFTRoundedFont(14, UIFontWeightHeavy);
            badge.textColor = UIColor.whiteColor;
            badge.backgroundColor = UIColor.systemGreenColor;
            badge.layer.cornerRadius = 5;
            badge.clipsToBounds = YES;
            [t addSubview:badge];
        }
        [self addSubview:t];
    }
    _h.constant = rows * tile.height + (rows - 1) * 10;
}
@end

#pragma mark - Comp card

#pragma mark - Trait hex

static NSArray *StyleColors(NSString *style) {
    NSString *s = style.lowercaseString;
    if ([s isEqualToString:@"chromatic"] || [s isEqualToString:@"prismatic"])
        return @[[UIColor colorWithRed:0.62 green:0.92 blue:0.98 alpha:1], [UIColor colorWithRed:0.86 green:0.55 blue:0.98 alpha:1]];
    if ([s isEqualToString:@"unique"])
        return @[[UIColor colorWithRed:0.98 green:0.55 blue:0.75 alpha:1], [UIColor colorWithRed:0.80 green:0.30 blue:0.55 alpha:1]];
    if ([s isEqualToString:@"gold"])
        return @[[UIColor colorWithRed:1.00 green:0.84 blue:0.42 alpha:1], [UIColor colorWithRed:0.82 green:0.58 blue:0.18 alpha:1]];
    if ([s isEqualToString:@"silver"])
        return @[[UIColor colorWithRed:0.82 green:0.87 blue:0.92 alpha:1], [UIColor colorWithRed:0.55 green:0.62 blue:0.70 alpha:1]];
    return @[[UIColor colorWithRed:0.86 green:0.58 blue:0.42 alpha:1], [UIColor colorWithRed:0.62 green:0.38 blue:0.26 alpha:1]];
}

// Ô lục giác tộc/hệ như lolchess: nền màu theo bậc (đồng/bạc/vàng/cầu vồng), biểu tượng tối ở giữa.
@interface TFTTraitHexView : UIView
@property (nonatomic, strong) TFTMetaTrait *trait;
@end

@implementation TFTTraitHexView {
    UIImageView *_icon;
}
- (instancetype)initWithTrait:(TFTMetaTrait *)t side:(CGFloat)side {
    if ((self = [super initWithFrame:CGRectMake(0, 0, side, side)])) {
        _trait = t;
        self.opaque = NO;
        self.backgroundColor = UIColor.clearColor;
        _icon = [[UIImageView alloc] initWithFrame:CGRectInset(self.bounds, side * 0.22, side * 0.22)];
        _icon.contentMode = UIViewContentModeScaleAspectFit;
        _icon.tintColor = [UIColor colorWithRed:0.08 green:0.08 blue:0.1 alpha:1];
        [self addSubview:_icon];
        __weak UIImageView *weakIcon = _icon;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            UIImage *img = [TFTImageLoader cachedImageForURL:t.imageURL];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (img) weakIcon.image = [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
            });
        });
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reloadIcon:) name:TFTImageLoaderDidLoadNotification object:nil];
        [[self.widthAnchor constraintEqualToConstant:side] setActive:YES];
        [[self.heightAnchor constraintEqualToConstant:side] setActive:YES];
        self.isAccessibilityElement = YES;
        self.accessibilityLabel = [NSString stringWithFormat:@"%@ %ld", t.name, (long)t.count];
    }
    return self;
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
- (void)reloadIcon:(NSNotification *)n {
    if (![n.object isEqual:_trait.imageURL]) return;
    UIImage *img = [TFTImageLoader cachedImageForURL:_trait.imageURL];
    if (img) _icon.image = [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}
- (void)drawRect:(CGRect)rect {
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    CGFloat r = MIN(w, h) / 2.0 - 0.5, cx = w / 2, cy = h / 2;
    UIBezierPath *hex = [UIBezierPath bezierPath];
    for (int k = 0; k < 6; k++) {
        CGFloat a = (CGFloat)(-M_PI_2 + k * M_PI / 3);
        CGPoint p = CGPointMake(cx + r * cos(a), cy + r * sin(a));
        if (k == 0) [hex moveToPoint:p]; else [hex addLineToPoint:p];
    }
    [hex closePath];
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSaveGState(ctx);
    [hex addClip];
    NSArray *cols = StyleColors(_trait.style);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGGradientRef g = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)@[(id)[cols[0] CGColor], (id)[cols[1] CGColor]], NULL);
    CGContextDrawLinearGradient(ctx, g, CGPointMake(0, 0), CGPointMake(w, h), 0);
    CGGradientRelease(g);
    CGColorSpaceRelease(cs);
    CGContextRestoreGState(ctx);
    [[UIColor colorWithWhite:0 alpha:0.35] setStroke];
    hex.lineWidth = 1;
    [hex stroke];
}
@end

#pragma mark - Comp card (kiểu lolchess)

// Nhãn bo tròn có khoảng đệm (chip).
@interface TFTChipLabel : UILabel
@end
@implementation TFTChipLabel
- (CGSize)intrinsicContentSize { CGSize s = [super intrinsicContentSize]; return CGSizeMake(s.width + 16, s.height + 8); }
- (void)drawTextInRect:(CGRect)r { [super drawTextInRect:UIEdgeInsetsInsetRect(r, UIEdgeInsetsMake(4, 8, 4, 8))]; }
@end

static TFTChipLabel *Chip(NSString *text, UIColor *fg, UIColor *bg, CGFloat fs) {
    TFTChipLabel *l = [TFTChipLabel new];
    l.text = text;
    l.font = TFTRoundedFont(fs, UIFontWeightBold);
    l.textColor = fg;
    l.backgroundColor = bg;
    l.layer.cornerRadius = 9;
    l.layer.cornerCurve = kCACornerCurveContinuous;
    l.clipsToBounds = YES;
    [l setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    return l;
}

// The library uses a quiet surface. Keep the shared coach/HUD card unchanged.
static UIColor *LibraryInk(void) { return [UIColor colorWithRed:.055 green:.071 blue:.11 alpha:1]; }
static UIColor *LibrarySurface(void) { return [UIColor colorWithRed:.094 green:.12 blue:.17 alpha:1]; }
static UIColor *LibraryMuted(void) { return [UIColor colorWithRed:.68 green:.74 blue:.82 alpha:1]; }
static UIColor *LibraryAccent(void) { return [UIColor colorWithRed:.44 green:.88 blue:.81 alpha:1]; }
static UIColor *LibraryAmber(void) { return [UIColor colorWithRed:1 green:.8 blue:.42 alpha:1]; }
static UIFont *LibraryFont(CGFloat points, UIFontWeight weight, CGFloat limit) {
    return [UIFontMetrics.defaultMetrics scaledFontForFont:TFTRoundedFont(points, weight) maximumPointSize:limit];
}

static NSString *ReferenceStats(TFTMetaComp *comp) {
    NSMutableArray<NSString *> *facts = [NSMutableArray array];
    if (TFTReferenceHasAverage(comp.avgPlace)) [facts addObject:[NSString stringWithFormat:
        TFTL(@"Hạng TB %.2f", @"Avg %.2f"), comp.avgPlace]];
    if (TFTReferenceHasRate(comp.top4Rate)) [facts addObject:[NSString stringWithFormat:@"Top 4  %.1f%%", 100 * comp.top4Rate]];
    if (comp.games > 0) {
        NSString *n = [NSNumberFormatter localizedStringFromNumber:@(comp.games) numberStyle:NSNumberFormatterDecimalStyle];
        [facts addObject:[NSString stringWithFormat:TFTL(@"%@ trận", @"%@ games"), n]];
    } else if (facts.count) {
        [facts addObject:TFTL(@"Chưa rõ cỡ mẫu", @"Sample unknown")];
    } else {
        [facts addObject:TFTL(@"Chưa có số liệu xếp hạng", @"No placement data")];
    }
    return [facts componentsJoinedByString:@"   ·   "];
}

@interface TFTCompCardView ()
@property (nonatomic) BOOL libraryCard;
@end

// Thẻ đội gọn, dễ nhìn: ô bậc lớn bên trái, tên to, các chip (kiểu chơi, độ khó, số liệu, nguồn), tộc hệ, hàng tướng lớn.
@implementation TFTCompCardView {
    CAGradientLayer *_glow;
    UIView *_tierTile;
    CAGradientLayer *_tierGrad;
    UILabel *_tierBadge;
    UILabel *_title;
    UIStackView *_chips;
    UIStackView *_traitsRow;
    UIView *_unitsBox;
    UILabel *_detail;
    NSLayoutConstraint *_unitsHeight;
    TFTMetaComp *_comp;
    CGFloat _laidOutWidth;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _fontSize = 16;
        _maxTileSide = 50;
        self.backgroundColor = [UIColor colorWithRed:0.10 green:0.105 blue:0.14 alpha:1];
        self.layer.cornerRadius = 18;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.borderWidth = 1;
        self.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.07].CGColor;
        self.clipsToBounds = YES;

        _glow = [CAGradientLayer layer];
        _glow.startPoint = CGPointMake(0, 0);
        _glow.endPoint = CGPointMake(1, 0.8);
        [self.layer addSublayer:_glow];

        _tierTile = [UIView new];
        _tierTile.layer.cornerRadius = 13;
        _tierTile.layer.cornerCurve = kCACornerCurveContinuous;
        _tierTile.clipsToBounds = YES;
        _tierTile.translatesAutoresizingMaskIntoConstraints = NO;
        _tierGrad = [CAGradientLayer layer];
        _tierGrad.frame = CGRectMake(0, 0, 48, 48);
        _tierGrad.startPoint = CGPointMake(0, 0);
        _tierGrad.endPoint = CGPointMake(1, 1);
        [_tierTile.layer addSublayer:_tierGrad];
        _tierBadge = [UILabel new];
        _tierBadge.textAlignment = NSTextAlignmentCenter;
        _tierBadge.textColor = [UIColor colorWithRed:0.07 green:0.07 blue:0.09 alpha:1];
        _tierBadge.translatesAutoresizingMaskIntoConstraints = NO;
        [_tierTile addSubview:_tierBadge];

        _title = [UILabel new];
        _title.numberOfLines = 2;
        _title.textColor = UIColor.whiteColor;
        _title.translatesAutoresizingMaskIntoConstraints = NO;

        _chips = [UIStackView new];
        _chips.spacing = 6;
        _chips.alignment = UIStackViewAlignmentCenter;
        _chips.translatesAutoresizingMaskIntoConstraints = NO;

        _traitsRow = [UIStackView new];
        _traitsRow.spacing = 4;
        _traitsRow.alignment = UIStackViewAlignmentCenter;
        _traitsRow.translatesAutoresizingMaskIntoConstraints = NO;

        _unitsBox = [UIView new];
        _unitsBox.translatesAutoresizingMaskIntoConstraints = NO;

        _detail = [UILabel new];
        _detail.numberOfLines = 0;
        _detail.textColor = [UIColor colorWithWhite:0.72 alpha:1];
        _detail.translatesAutoresizingMaskIntoConstraints = NO;

        for (UIView *v in @[_tierTile, _title, _chips, _traitsRow, _unitsBox, _detail]) [self addSubview:v];
        _unitsHeight = [_unitsBox.heightAnchor constraintEqualToConstant:10];
        CGFloat L = 14;
        [NSLayoutConstraint activateConstraints:@[
            [_tierTile.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:L],
            [_tierTile.topAnchor constraintEqualToAnchor:self.topAnchor constant:14],
            [_tierTile.widthAnchor constraintEqualToConstant:48],
            [_tierTile.heightAnchor constraintEqualToConstant:48],
            [_tierBadge.centerXAnchor constraintEqualToAnchor:_tierTile.centerXAnchor],
            [_tierBadge.centerYAnchor constraintEqualToAnchor:_tierTile.centerYAnchor],
            [_title.leadingAnchor constraintEqualToAnchor:_tierTile.trailingAnchor constant:12],
            [_title.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-14],
            [_title.topAnchor constraintEqualToAnchor:self.topAnchor constant:13],
            [_chips.leadingAnchor constraintEqualToAnchor:_title.leadingAnchor],
            [_chips.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-14],
            [_chips.topAnchor constraintEqualToAnchor:_title.bottomAnchor constant:6],
            [_traitsRow.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:L],
            [_traitsRow.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-14],
            [_traitsRow.topAnchor constraintGreaterThanOrEqualToAnchor:_tierTile.bottomAnchor constant:12],
            [_traitsRow.topAnchor constraintGreaterThanOrEqualToAnchor:_chips.bottomAnchor constant:12],
            [_unitsBox.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:L - 2],
            [_unitsBox.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12],
            [_unitsBox.topAnchor constraintEqualToAnchor:_traitsRow.bottomAnchor constant:10],
            _unitsHeight,
            [_detail.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:L],
            [_detail.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-14],
            [_detail.topAnchor constraintEqualToAnchor:_unitsBox.bottomAnchor constant:6],
            [_detail.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-12],
        ]];
        NSLayoutConstraint *tight = [_traitsRow.topAnchor constraintEqualToAnchor:_tierTile.bottomAnchor constant:12];
        tight.priority = UILayoutPriorityDefaultLow;
        tight.active = YES;
        [self applyFonts];
    }
    return self;
}

- (void)setFontSize:(CGFloat)fontSize { _fontSize = fontSize; [self applyFonts]; _laidOutWidth = 0; [self setNeedsLayout]; }
- (void)setMaxTileSide:(CGFloat)m { _maxTileSide = m; _laidOutWidth = 0; [self setNeedsLayout]; }

- (void)applyFonts {
    if (_libraryCard) {
        _title.font = LibraryFont(19, UIFontWeightBold, 28);
        _title.numberOfLines = 0;
        _tierBadge.font = LibraryFont(24, UIFontWeightBold, 30);
        _detail.font = LibraryFont(13, UIFontWeightSemibold, 19);
        _detail.textColor = LibraryMuted();
        return;
    }
    _title.font = TFTRoundedFont(MAX(18, MIN(_fontSize + 2, 21)), UIFontWeightHeavy);
    _tierBadge.font = TFTRoundedFont(27, UIFontWeightBlack);
    _detail.font = TFTRoundedFont(14, UIFontWeightRegular);
}

- (void)setTierColor:(UIColor *)tc {
    CGFloat h = 0, sa = 0, b = .7, a = 1;
    [tc getHue:&h saturation:&sa brightness:&b alpha:&a];
    if (_libraryCard) {
        UIColor *ink = [UIColor colorWithHue:h saturation:sa * .59 brightness:1 alpha:1];
        self.backgroundColor = LibrarySurface();
        _tierBadge.textColor = ink;
        _tierTile.layer.borderWidth = 1;
        _tierTile.layer.borderColor = [ink colorWithAlphaComponent:.28].CGColor;
        _tierGrad.colors = @[(id)[ink colorWithAlphaComponent:.19].CGColor, (id)[ink colorWithAlphaComponent:.08].CGColor];
        _glow.colors = @[(id)[ink colorWithAlphaComponent:.045].CGColor, (id)UIColor.clearColor.CGColor];
        return;
    }
    _tierGrad.colors = @[(id)[UIColor colorWithHue:h saturation:sa * 0.8 brightness:MIN(1, b + 0.12) alpha:1].CGColor,
                         (id)[UIColor colorWithHue:h saturation:sa brightness:b * 0.82 alpha:1].CGColor];
    _glow.colors = @[(id)[tc colorWithAlphaComponent:0.20].CGColor, (id)[tc colorWithAlphaComponent:0].CGColor];
}

- (void)clearChips {
    for (UIView *v in _chips.arrangedSubviews) { [_chips removeArrangedSubview:v]; [v removeFromSuperview]; }
}

- (void)showPlaceholder:(NSString *)text {
    _comp = nil;
    [self setTierColor:UIColor.systemGrayColor];
    _tierBadge.text = @"?";
    _title.text = text;
    _detail.text = @"";
    [self clearChips];
    for (UIView *v in _traitsRow.arrangedSubviews) { [_traitsRow removeArrangedSubview:v]; [v removeFromSuperview]; }
    for (UIView *v in _unitsBox.subviews) [v removeFromSuperview];
    _unitsHeight.constant = 0;
}

static NSString *ShortStyle(NSString *lv) {
    if (!lv.length) return nil;
    NSString *s = [lv componentsSeparatedByString:@" · "].firstObject;
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"^(\\d)-Cost\\s+" options:NSRegularExpressionCaseInsensitive error:nil];
    NSTextCheckingResult *m = [re firstMatchInString:s options:0 range:NSMakeRange(0, s.length)];
    if (m) s = [NSString stringWithFormat:@"%@ · %@%@", [s substringFromIndex:NSMaxRange(m.range)], [s substringWithRange:[m rangeAtIndex:1]], TFTL(@" vàng", @"-cost")];
    return s;
}

- (void)layoutTraitsForComp:(TFTMetaComp *)comp width:(CGFloat)width {
    for (UIView *v in _traitsRow.arrangedSubviews) { [_traitsRow removeArrangedSubview:v]; [v removeFromSuperview]; }
    NSUInteger maxT = 8;
    if (_libraryCard && width > 0 && comp.traits.count * 32 > width)
        maxT = MIN(maxT, (NSUInteger)MAX(1, floor((width - 34) / 32)));
    for (NSUInteger i = 0; i < MIN(maxT, comp.traits.count); i++) {
        [_traitsRow addArrangedSubview:[[TFTTraitHexView alloc] initWithTrait:comp.traits[i] side:28]];
    }
    if (comp.traits.count > maxT) {
        UILabel *more = [UILabel new];
        more.text = [NSString stringWithFormat:@"+%lu", (unsigned long)(comp.traits.count - maxT)];
        more.font = TFTRoundedFont(13, UIFontWeightBold);
        more.textColor = [UIColor colorWithWhite:0.6 alpha:1];
        [_traitsRow addArrangedSubview:more];
    }
}

- (void)showComp:(TFTMetaComp *)comp {
    if (!comp) { [self showPlaceholder:TFTL(@"Chưa chọn đội hình", @"No comp selected")]; return; }
    _comp = comp;
    UIColor *tc = TFTTierColor(comp.tier);
    [self setTierColor:tc];
    _tierBadge.text = comp.tier.length ? comp.tier : @"–";
    _title.text = comp.name ?: @"";

    [self clearChips];
    NSString *style = ShortStyle(comp.levelling);
    if (_libraryCard) {
        // One wrapping line instead of five competing, truncating chips.
        NSMutableArray *context = [NSMutableArray array];
        if (comp.source.length) {
            [context addObject:comp.source];
            if ([TFTMetaStore.shared referenceRefreshFailedForSource:comp.source]) [context addObject:TFTL(@"Bản lưu", @"Cached")];
            else if ([TFTMetaStore.shared referenceAgeForSource:comp.source] == TFTReferenceStale)
                [context addObject:TFTL(@"Dữ liệu cũ", @"Outdated")];
        }
        if (style.length) [context addObject:style];
        NSString *difficulty = comp.difficulty.uppercaseString;
        if (difficulty.length) {
            NSDictionary *names = @{@"EASY": TFTL(@"Dễ", @"Easy"), @"MEDIUM": TFTL(@"Vừa", @"Medium"),
                                    @"HARD": TFTL(@"Khó", @"Hard")};
            [context addObject:names[difficulty] ?: difficulty];
        }
        if (comp.tag.length) [context addObject:comp.tag];
        UILabel *line = [UILabel new];
        line.font = LibraryFont(13, UIFontWeightMedium, 19);
        line.numberOfLines = 0;
        line.textColor = LibraryMuted();
        line.text = [context componentsJoinedByString:@"  ·  "];
        [_chips addArrangedSubview:line];
        _detail.text = ReferenceStats(comp);
    } else {
        CGFloat cf = 13;
        if (style.length) [_chips addArrangedSubview:Chip(style, UIColor.whiteColor, [UIColor colorWithWhite:1 alpha:0.12], cf)];
        NSString *df = comp.difficulty.uppercaseString;
        if (df.length) {
            BOOL easy = [df isEqualToString:@"EASY"], hard = [df isEqualToString:@"HARD"];
            UIColor *c = easy ? [UIColor colorWithRed:0.35 green:0.85 blue:0.5 alpha:1] : (hard ? [UIColor colorWithRed:1 green:0.42 blue:0.42 alpha:1] : [UIColor colorWithRed:1 green:0.72 blue:0.3 alpha:1]);
            NSString *t = easy ? TFTL(@"Dễ", @"Easy") : (hard ? TFTL(@"Khó", @"Hard") : TFTL(@"Vừa", @"Medium"));
            [_chips addArrangedSubview:Chip(t, c, [c colorWithAlphaComponent:0.16], cf)];
        }
        if (comp.tag.length) {
            UIColor *c = [UIColor colorWithRed:1 green:0.45 blue:0.75 alpha:1];
            [_chips addArrangedSubview:Chip(comp.tag, c, [c colorWithAlphaComponent:0.16], cf)];
        }
        if (comp.top4Rate > 0) {
            UIColor *c = [UIColor colorWithRed:0.45 green:0.75 blue:1 alpha:1];
            [_chips addArrangedSubview:Chip([NSString stringWithFormat:@"Top4 %.0f%%", comp.top4Rate * 100], c, [c colorWithAlphaComponent:0.16], cf)];
        }
        NSString *src = [comp.source isEqualToString:@"TFT Academy"] ? @"Academy" : comp.source;
        if (src.length) [_chips addArrangedSubview:Chip(src, [UIColor colorWithWhite:0.62 alpha:1], [UIColor colorWithWhite:1 alpha:0.06], 11)];
    }

    if (_libraryCard) {
        _laidOutWidth = 0;
        [self setNeedsLayout];
        return;
    }
    [self layoutTraitsForComp:comp width:0];
    if (_compact) {
        _detail.text = @"";
    } else {
        NSMutableArray *lines = [NSMutableArray array];
        for (TFTMetaUnit *u in comp.units) {
            if (!u.items.count) continue;
            NSMutableArray *names = [NSMutableArray array];
            for (TFTMetaItem *it in u.items) [names addObject:it.name];
            [lines addObject:[NSString stringWithFormat:@"%@: %@", u.name, [names componentsJoinedByString:@", "]]];
        }
        _detail.text = [lines componentsJoinedByString:@"\n"];
    }
    _laidOutWidth = 0;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    _glow.frame = self.bounds;
    [CATransaction commit];
    [self layoutUnitsForBoxWidth:_unitsBox.bounds.size.width];
}

- (void)layoutUnitsForCardWidth:(CGFloat)cardWidth {
    [self layoutUnitsForBoxWidth:cardWidth - (_libraryCard ? 24 : 22)];
}

// Tướng xếp 1 hàng như lolchess; nếu quá chật (ảnh < 32) thì chia 2 hàng.
- (void)layoutUnitsForBoxWidth:(CGFloat)w {
    if (w <= 0 || w == _laidOutWidth) return;
    _laidOutWidth = w;
    for (UIView *v in _unitsBox.subviews) [v removeFromSuperview];
    if (_libraryCard) [self layoutTraitsForComp:_comp width:w - 4];
    NSUInteger n = _comp.units.count;
    if (!n) { _unitsHeight.constant = 0; return; }
    CGFloat gap = _libraryCard ? 6 : 4;
    NSUInteger perRow = _libraryCard ? TFTReferenceColumns(n, w, gap) : n;
    CGFloat side = MIN(_maxTileSide, floor((w - gap * (perRow - 1)) / perRow));
    if (!_libraryCard && side < 42) {   // quá nhỏ thì chia 2 hàng cho ảnh tướng to, dễ nhìn
        perRow = (NSUInteger)ceil(n / 2.0);
        side = MIN(_maxTileSide, floor((w - gap * (perRow - 1)) / perRow));
    }
    CGSize tile = [TFTUnitTile sizeForSide:side fontSize:11];
    NSUInteger rows = (n + perRow - 1) / perRow;
    for (NSUInteger i = 0; i < n; i++) {
        NSUInteger r = i / perRow, c = i % perRow;
        TFTUnitTile *t = [[TFTUnitTile alloc] initWithUnit:_comp.units[i] side:side fontSize:11];
        NSUInteger inRow = MIN(perRow, n - r * perRow);
        CGFloat inset = _libraryCard ? floor((w - (tile.width + gap) * inRow + gap) * .5) : 0;
        t.frame = CGRectMake(inset + c * (tile.width + gap), r * (tile.height + 8), tile.width, tile.height);
        [_unitsBox addSubview:t];
    }
    _unitsHeight.constant = rows * tile.height + (rows - 1) * 8;
}
@end

#pragma mark - Comp list

@interface TFTCompCell : UITableViewCell
@property (nonatomic, strong) TFTCompCardView *card;
@end

@implementation TFTCompCell
- (CGSize)systemLayoutSizeFittingSize:(CGSize)target withHorizontalFittingPriority:(UILayoutPriority)h verticalFittingPriority:(UILayoutPriority)v {
    [_card layoutUnitsForCardWidth:target.width - 8];
    return [super systemLayoutSizeFittingSize:target withHorizontalFittingPriority:h verticalFittingPriority:v];
}
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid {
    if ((self = [super initWithStyle:style reuseIdentifier:rid])) {
        self.backgroundColor = UIColor.clearColor;
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _card = [TFTCompCardView new];
        _card.compact = YES;
        _card.libraryCard = YES;
        _card.layer.cornerRadius = 20;
        self.isAccessibilityElement = YES;
        _card.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:_card];
        [NSLayoutConstraint activateConstraints:@[
            [_card.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:4],
            [_card.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-4],
            [_card.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:7],
            [_card.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-7],
        ]];
    }
    return self;
}
@end

@interface TFTCompListViewController () <UISearchResultsUpdating>
@end

@implementation TFTCompListViewController {
    BOOL _browse;
    CGFloat _fontSize;
    NSString *_selectedId;
    TFTCompPickHandler _onPick;
    UISegmentedControl *_seg;
    UILabel *_headerLabel;
    UILabel *_status;
    UIButton *_emptyAction;
    TFTReferenceState _state;
    NSArray<TFTMetaComp *> *_rows;
    NSString *_query;
}

- (instancetype)initWithFontSize:(CGFloat)fontSize selectedId:(NSString *)selectedId onPick:(TFTCompPickHandler)onPick {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _fontSize = fontSize;
        _selectedId = [selectedId copy];
        _onPick = [onPick copy];
        _query = @"";
    }
    return self;
}

- (instancetype)initBrowseWithFontSize:(CGFloat)fontSize {
    if ((self = [self initWithFontSize:fontSize selectedId:nil onPick:^(TFTMetaComp *c, int i) {}])) _browse = YES;
    return self;
}

- (void)setFontSize:(CGFloat)fontSize { _fontSize = fontSize; [self.tableView reloadData]; }

- (void)toggleLanguage { TFTSetEnglish(!TFTIsEnglish()); }

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (_browse) { _selectedId = [NSUserDefaults.standardUserDefaults stringForKey:@"selectedMetaCompId"]; [self reload]; }
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.title = _browse ? TFTL(@"Đội hình meta", @"Meta comps") : TFTL(@"Chọn đội hình meta", @"Pick a meta comp");
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.backgroundColor = LibraryInk();
    self.tableView.tintColor = LibraryAccent();
    self.tableView.sectionHeaderTopPadding = 0;
    self.tableView.sectionHeaderHeight = UITableViewAutomaticDimension;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 230;
    [self.tableView registerClass:[TFTCompCell class] forCellReuseIdentifier:@"comp"];
    [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"plain"];

    if (_browse) {
        UIBarButtonItem *lang = [[UIBarButtonItem alloc] initWithTitle:TFTL(@"EN", @"VI") style:UIBarButtonItemStylePlain target:self action:@selector(toggleLanguage)];
        [lang setTitleTextAttributes:@{NSFontAttributeName: TFTRoundedFont(19, UIFontWeightBold)} forState:UIControlStateNormal];
        self.navigationItem.rightBarButtonItem = lang;
    } else {
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:TFTBadgeIcon(@"checkmark", [UIColor colorWithRed:0.2 green:0.75 blue:0.45 alpha:1], 28) style:UIBarButtonItemStylePlain target:self action:@selector(close)];
    }

    UISearchController *sc = [[UISearchController alloc] initWithSearchResultsController:nil];
    sc.searchResultsUpdater = self;
    sc.obscuresBackgroundDuringPresentation = NO;
    sc.searchBar.placeholder = TFTL(@"Tìm đội hình hoặc tướng", @"Search comps or champions");
    sc.searchBar.searchTextField.backgroundColor = LibrarySurface();
    sc.searchBar.searchTextField.textColor = UIColor.whiteColor;
    sc.searchBar.tintColor = LibraryAccent();
    self.navigationItem.searchController = sc;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 122)];
    _seg = [[UISegmentedControl alloc] initWithItems:@[TFTL(@"Tất cả", @"All"), @"Academy", @"lolchess", @"MetaTFT"]];
    _seg.selectedSegmentIndex = 0;
    _seg.backgroundColor = LibrarySurface();
    _seg.selectedSegmentTintColor = LibraryAccent();
    [_seg setTitleTextAttributes:@{NSFontAttributeName: TFTRoundedFont(13, UIFontWeightSemibold),
                                   NSForegroundColorAttributeName: LibraryMuted()} forState:UIControlStateNormal];
    [_seg setTitleTextAttributes:@{NSFontAttributeName: TFTRoundedFont(13, UIFontWeightBold),
                                   NSForegroundColorAttributeName: LibraryInk()} forState:UIControlStateSelected];
    [_seg addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];

    _headerLabel = [UILabel new];
    _headerLabel.numberOfLines = 0;
    _headerLabel.font = LibraryFont(18, UIFontWeightBold, 27);
    _headerLabel.textColor = UIColor.whiteColor;
    _headerLabel.adjustsFontForContentSizeCategory = YES;
    _status = [UILabel new];
    _status.numberOfLines = 0;
    _status.font = LibraryFont(13, UIFontWeightRegular, 19);
    _status.adjustsFontForContentSizeCategory = YES;

    UIButton *info = [UIButton buttonWithType:UIButtonTypeSystem];
    [info setImage:[UIImage systemImageNamed:@"info.circle"] forState:UIControlStateNormal];
    info.tintColor = LibraryAccent();
    info.accessibilityLabel = TFTL(@"Nguồn và thời gian cập nhật", @"Sources and update times");
    [info addTarget:self action:@selector(showReferenceSources) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *summary = [[UIStackView alloc] initWithArrangedSubviews:@[_headerLabel, _status]];
    summary.axis = UILayoutConstraintAxisVertical;
    summary.spacing = 3;
    UIStackView *overview = [[UIStackView alloc] initWithArrangedSubviews:@[summary, info]];
    overview.alignment = UIStackViewAlignmentCenter;
    overview.spacing = 8;

    _emptyAction = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *action = [UIButtonConfiguration tintedButtonConfiguration];
    action.baseForegroundColor = LibraryAccent();
    action.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    _emptyAction.configuration = action;
    [_emptyAction addTarget:self action:@selector(resolveEmptyState) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:@[_seg, overview, _emptyAction]];
    content.axis = UILayoutConstraintAxisVertical;
    content.spacing = 14;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:content];
    NSLayoutConstraint *buttonHeight = [_emptyAction.heightAnchor constraintGreaterThanOrEqualToConstant:46];
    buttonHeight.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [content.topAnchor constraintEqualToAnchor:header.topAnchor constant:8],
        [content.leadingAnchor constraintEqualToAnchor:header.layoutMarginsGuide.leadingAnchor],
        [content.trailingAnchor constraintEqualToAnchor:header.layoutMarginsGuide.trailingAnchor],
        [content.bottomAnchor constraintEqualToAnchor:header.bottomAnchor constant:-8],
        [_seg.heightAnchor constraintEqualToConstant:42],
        [info.heightAnchor constraintEqualToConstant:44], [info.widthAnchor constraintEqualToConstant:44],
        buttonHeight,
    ]];
    header.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(0, 20, 0, 20);
    self.tableView.tableHeaderView = header;

    self.refreshControl = [UIRefreshControl new];
    [self.refreshControl addTarget:self action:@selector(pullRefresh) forControlEvents:UIControlEventValueChanged];

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reload) name:TFTMetaStoreDidUpdateNotification object:nil];
    [self reload];
    [TFTMetaStore.shared refreshIfStale];
}

- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    // UITableView does not self-size tableHeaderView. Refit on rotation,
    // Dynamic Type changes, longer translations and switching error states.
    UIView *header = self.tableView.tableHeaderView;
    CGFloat width = self.tableView.bounds.size.width;
    if (!header || width <= 0) return;
    CGSize size = [header systemLayoutSizeFittingSize:CGSizeMake(width, 0)
                       withHorizontalFittingPriority:UILayoutPriorityRequired
                             verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    CGFloat height = ceil(size.height);
    if (height > 0 && (fabs(height - header.bounds.size.height) >= 1 || header.bounds.size.width != width)) {
        header.frame = CGRectMake(0, 0, width, height);
        self.tableView.tableHeaderView = header;
    }
}

- (void)pullRefresh {
    __weak typeof(self) weakSelf = self;
    [TFTMetaStore.shared refreshWithCompletion:^(BOOL ok, NSString *message) {
        // The store's notification refreshes the labels, including partial failures.
        [weakSelf.refreshControl endRefreshing];
    }];
}

static NSArray<NSString *> *ReferenceSources(void) {
    return @[@"TFT Academy", @"lolchess", @"MetaTFT"];
}

static NSString *ReferenceDateText(NSDate *date) {
    return date ? [NSDateFormatter localizedStringFromDate:date dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle]
                : TFTL(@"Chưa rõ ngày cập nhật", @"Update time unknown");
}

- (void)showReferenceSources {
    TFTMetaStore *store = TFTMetaStore.shared;
    NSMutableArray *lines = [NSMutableArray array];
    NSArray *comps = store.comps;
    for (NSString *source in ReferenceSources()) {
        NSUInteger count = 0;
        for (TFTMetaComp *c in comps) if ([c.source isEqualToString:source]) ++count;
        NSString *patch = [store referencePatchForSource:source];
        NSString *date = count ? ReferenceDateText([store referenceDateForSource:source])
                               : TFTL(@"Chưa có dữ liệu", @"No data");
        if ([store referenceRefreshFailedForSource:source] && count)
            date = [TFTL(@"Bản lưu · ", @"Cached · ") stringByAppendingString:date];
        [lines addObject:[NSString stringWithFormat:@"%@%@%@ · %lu\n%@", source, patch.length ? @" · " : @"",
                          patch, (unsigned long)count, date]];
    }
    [lines addObject:TFTL(@"Hạng trung bình và Top 4 là số liệu của từng đội hình, không phải dự đoán kết quả của bạn. Bậc MetaTFT do ứng dụng tính từ hạng trung bình.",
                          @"Average placement and Top 4 describe recorded games, not your predicted result. The app derives MetaTFT tiers from average placement.")];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:TFTL(@"Nguồn dữ liệu", @"Data sources")
        message:[lines componentsJoinedByString:@"\n\n"] preferredStyle:UIAlertControllerStyleAlert];
    [sheet addAction:[UIAlertAction actionWithTitle:TFTL(@"Đóng", @"Close") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)resolveEmptyState {
    if (_state == TFTReferenceNoMatches) {
        self.navigationItem.searchController.searchBar.text = @"";
        _query = @"";
        [self reload];
    } else if (_state == TFTReferenceNoSource) {
        _seg.selectedSegmentIndex = 0;
        [self reload];
    } else if (_state == TFTReferenceNoData) {
        [self pullRefresh];
    }
}

- (void)updateSearchResultsForSearchController:(UISearchController *)sc {
    _query = [sc.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    [self reload];
}

- (void)reload {
    TFTMetaStore *s = TFTMetaStore.shared;
    NSArray *sources = ReferenceSources();
    NSArray<TFTMetaComp *> *comps = s.comps;
    NSInteger index = _seg.selectedSegmentIndex;
    NSString *source = (index > 0 && index <= (NSInteger)sources.count) ? sources[index-1] : nil;
    NSMutableArray *rows = [NSMutableArray array];
    NSUInteger sourceCount = 0;
    for (TFTMetaComp *c in comps) {
        if (source && ![source isEqualToString:c.source]) continue;
        ++sourceCount;
        if (_query.length) {
            NSString *hay = [NSString stringWithFormat:@"%@ %@", c.name ?: @"", c.unitsCSV ?: @""];
            if ([hay rangeOfString:_query options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].location == NSNotFound)
                continue;
        }
        [rows addObject:c];
    }
    _rows = rows;
    _state = TFTReferenceListState(rows.count, comps.count, sourceCount, _query.length > 0, s.isRefreshing);
    _status.textColor = LibraryMuted();
    NSString *action = nil;
    switch (_state) {
        case TFTReferenceNoMatches:
            _headerLabel.text = TFTL(@"Không tìm thấy đội phù hợp", @"No matching comps");
            _status.text = TFTL(@"Thử tên tướng ngắn hơn hoặc xóa từ khóa.", @"Try a shorter champion name or clear your search.");
            action = TFTL(@"Xóa từ khóa", @"Clear search");
            break;
        case TFTReferenceNoSource:
            _headerLabel.text = TFTL(@"Nguồn này chưa có đội hình", @"This source has no comps");
            _status.text = TFTL(@"Các nguồn khác vẫn có dữ liệu.", @"Other sources are available.");
            action = TFTL(@"Xem tất cả nguồn", @"Show all sources");
            break;
        case TFTReferenceNoData:
            _headerLabel.text = TFTL(@"Chưa có đội hình", @"No comps available");
            _status.text = TFTL(@"Kiểm tra kết nối rồi thử lại. Bạn cũng có thể kéo xuống để tải.", @"Check your connection and try again, or pull down to refresh.");
            action = TFTL(@"Thử lại", @"Try again");
            break;
        case TFTReferenceLoading:
            _headerLabel.text = TFTL(@"Đang tải đội hình…", @"Loading comps…");
            _status.text = source ?: @"TFT Academy · lolchess · MetaTFT";
            break;
        case TFTReferenceRows: {
            _headerLabel.text = [NSString stringWithFormat:TFTL(@"%lu đội hình", @"%lu comps"), (unsigned long)rows.count];
            if (s.isRefreshing) {
                _status.text = TFTL(@"Đang cập nhật…", @"Refreshing…");
                break;
            }
            NSInteger stale = 0, unknown = 0, failed = 0;
            NSDate *oldest = nil;
            for (NSString *provider in source ? @[source] : sources) {
                TFTReferenceAge age = [s referenceAgeForSource:provider];
                if (age == TFTReferenceUnknown) ++unknown;
                if (age == TFTReferenceStale) ++stale;
                if ([s referenceRefreshFailedForSource:provider]) ++failed;
                NSDate *stamp = [s referenceDateForSource:provider];
                if (stamp && (!oldest || [stamp compare:oldest] == NSOrderedAscending)) oldest = stamp;
            }
            if (failed || stale || unknown) {
                _status.textColor = LibraryAmber();
                if (source) {
                    NSString *prefix = failed ? TFTL(@"Bản lưu · ", @"Cached · ") : stale ? TFTL(@"Dữ liệu cũ · ", @"Outdated · ") : @"";
                    _status.text = [prefix stringByAppendingString:ReferenceDateText(oldest)];
                } else if (failed) {
                    _status.text = failed == (NSInteger)sources.count
                        ? TFTL(@"Đang dùng bản lưu. Kéo xuống để thử lại.", @"Showing saved data. Pull down to retry.")
                        : TFTL(@"Một số nguồn chưa cập nhật được.", @"Some sources could not be refreshed.");
                } else {
                    _status.text = TFTL(@"Có nguồn đã cũ hoặc chưa rõ ngày cập nhật.", @"Some sources are outdated or undated.");
                }
            } else {
                NSString *patch = source ? [s referencePatchForSource:source] : @"";
                NSString *label = patch.length ? patch : TFTL(@"Cập nhật", @"Updated");
                _status.text = [NSString stringWithFormat:@"%@ · %@", label, ReferenceDateText(oldest)];
            }
            break;
        }
    }
    _emptyAction.hidden = !action;
    if (action) {
        UIButtonConfiguration *config = _emptyAction.configuration;
        config.title = action;
        _emptyAction.configuration = config;
    }
    [self.tableView reloadData];
    [self.tableView setNeedsLayout];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }

- (void)tableView:(UITableView *)tv willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section != 0) return;
    [cell.layer removeAllAnimations];
    cell.alpha = 1;
    cell.transform = CGAffineTransformIdentity;
    if (UIAccessibilityIsReduceMotionEnabled() || tv.dragging || tv.decelerating || _query.length) return;
    cell.alpha = .72;
    [UIView animateWithDuration:.18 delay:0 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{ cell.alpha = 1; } completion:nil];
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return _rows.count;
    return (_query.length || _browse) ? 0 : tft_comp_count();
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return nil;
    return (_query.length || _browse) ? nil : TFTL(@"Có sẵn trong app (khi không có mạng)", @"Built-in (offline)");
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 0) {
        TFTCompCell *cell = [tv dequeueReusableCellWithIdentifier:@"comp" forIndexPath:ip];
        TFTMetaComp *c = _rows[ip.row];
        cell.card.fontSize = 18;
        cell.card.maxTileSide = 54;
        [cell.card showComp:c];
        BOOL sel = [c.compId isEqualToString:_selectedId];
        cell.card.layer.borderWidth = sel ? 2 : 1;
        cell.card.layer.borderColor = sel ? LibraryAccent().CGColor : [UIColor colorWithWhite:1 alpha:.085].CGColor;
        cell.accessibilityTraits = UIAccessibilityTraitButton | (sel ? UIAccessibilityTraitSelected : 0);
        cell.accessibilityLabel = [NSString stringWithFormat:@"%@, %@, %@, %@, %@", c.name ?: @"",
            c.tier ?: @"", c.source ?: @"", c.unitsCSV ?: @"", ReferenceStats(c)];
        NSMutableArray *details = [NSMutableArray array];
        for (TFTMetaUnit *unit in c.units) {
            NSMutableArray *items = [NSMutableArray array];
            for (TFTMetaItem *item in unit.items) if (item.name.length) [items addObject:item.name];
            if (items.count) [details addObject:[NSString stringWithFormat:@"%@: %@", unit.name ?: @"", [items componentsJoinedByString:@", "]]];
        }
        cell.accessibilityValue = [details componentsJoinedByString:@". "];
        cell.accessibilityHint = _browse ? TFTL(@"Xem chi tiết đội hình", @"Open comp details") : TFTL(@"Chọn đội hình này", @"Choose this comp");
        return cell;
    }
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:@"plain" forIndexPath:ip];
    const tft_comp_preset *p = tft_comp_get((int)ip.row);
    UIListContentConfiguration *cfg = [UIListContentConfiguration subtitleCellConfiguration];
    cfg.text = [NSString stringWithUTF8String:p->name] ?: @"";
    cfg.secondaryText = [NSString stringWithUTF8String:p->style_label] ?: @"";
    cfg.textProperties.font = TFTRoundedFont(_fontSize - 2, UIFontWeightSemibold);
    cfg.secondaryTextProperties.font = TFTRoundedFont(MAX(13, _fontSize - 5), UIFontWeightRegular);
    cell.contentConfiguration = cfg;
    NSString *pid = [@"preset:" stringByAppendingString:[NSString stringWithUTF8String:p->id] ?: @""];
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = [pid isEqualToString:_selectedId] ? [[UIImageView alloc] initWithImage:TFTBadgeIcon(@"checkmark", [UIColor colorWithRed:0.2 green:0.75 blue:0.45 alpha:1], 24)] : nil;
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    if (_browse) {
        if (ip.section != 0) return;
        NSInteger lvl = TFTGlobalCurrentLevel > 0 ? TFTGlobalCurrentLevel : 8;
        TFTCompDetailViewController *d = [[TFTCompDetailViewController alloc] initWithComp:_rows[ip.row] fontSize:_fontSize level:lvl];
        [self.navigationController pushViewController:d animated:YES];
        return;
    }
    if (ip.section == 0) {
        if (_onPick) _onPick(_rows[ip.row], -1);
    } else {
        if (_onPick) _onPick(nil, (int)ip.row);
    }
    [self close];
}
@end
