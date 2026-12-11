#import "tft_comp_views.h"
#import "tft_coach_screen.h"
#import "tft_lang.h"
#import <CommonCrypto/CommonDigest.h>
#import <objc/runtime.h>

#pragma mark - Image loader

static const void *kURLKey = &kURLKey;
NSString *const TFTImageLoaderDidLoadNotification = @"TFTImageLoaderDidLoadNotification";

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
    if (img) { [[self memory] setObject:img forKey:url]; return img; }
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
            [[self memory] setObject:im forKey:url];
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
        void (^apply)(UIImage *) = ^(UIImage *im) {
            if (!im) return;
            [[self memory] setObject:im forKey:url];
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
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:size * 0.46 weight:UIImageSymbolWeightSemibold];
        UIImage *glyph = [[UIImage systemImageNamed:symbol withConfiguration:cfg] imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
        if (glyph) {
            CGSize gs = glyph.size;
            [glyph drawInRect:CGRectMake((size - gs.width) / 2, (size - gs.height) / 2, gs.width, gs.height)];
        }
    }];
    img = [img imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    [cache setObject:img forKey:key];
    return img;
}

UIImage *TFTGlyph(NSString *symbol, UIColor *color, CGFloat pointSize) {
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:pointSize weight:UIImageSymbolWeightSemibold];
    return [[UIImage systemImageNamed:symbol withConfiguration:cfg] imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal];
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
            UIImageView *lock = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"lock.fill"]];
            lock.tintColor = UIColor.whiteColor;
            lock.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6];
            lock.contentMode = UIViewContentModeCenter;
            lock.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:MAX(7, side * 0.16) weight:UIImageSymbolWeightBold];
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

@implementation TFTCompCardView {
    UIView *_accent;
    UILabel *_tierBadge;
    UILabel *_title;
    UILabel *_subtitle;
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
        _maxTileSide = 44;
        self.backgroundColor = [UIColor colorWithRed:0.11 green:0.11 blue:0.15 alpha:1];
        self.layer.cornerRadius = 14;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.clipsToBounds = YES;

        _accent = [UIView new];
        _accent.translatesAutoresizingMaskIntoConstraints = NO;

        _tierBadge = [UILabel new];
        _tierBadge.textAlignment = NSTextAlignmentCenter;
        _tierBadge.textColor = [UIColor colorWithRed:0.08 green:0.08 blue:0.1 alpha:1];
        _tierBadge.layer.cornerRadius = 5;
        _tierBadge.clipsToBounds = YES;
        _tierBadge.translatesAutoresizingMaskIntoConstraints = NO;

        _title = [UILabel new];
        _title.numberOfLines = 1;
        _title.adjustsFontSizeToFitWidth = YES;
        _title.minimumScaleFactor = 0.75;
        _title.translatesAutoresizingMaskIntoConstraints = NO;

        _subtitle = [UILabel new];
        _subtitle.numberOfLines = 1;
        _subtitle.adjustsFontSizeToFitWidth = YES;
        _subtitle.minimumScaleFactor = 0.8;
        _subtitle.textColor = [UIColor colorWithWhite:0.6 alpha:1];
        _subtitle.translatesAutoresizingMaskIntoConstraints = NO;

        _traitsRow = [UIStackView new];
        _traitsRow.spacing = 4;
        _traitsRow.alignment = UIStackViewAlignmentCenter;
        _traitsRow.translatesAutoresizingMaskIntoConstraints = NO;

        _unitsBox = [UIView new];
        _unitsBox.translatesAutoresizingMaskIntoConstraints = NO;

        _detail = [UILabel new];
        _detail.numberOfLines = 0;
        _detail.textColor = [UIColor colorWithWhite:0.7 alpha:1];
        _detail.translatesAutoresizingMaskIntoConstraints = NO;

        for (UIView *v in @[_accent, _tierBadge, _title, _subtitle, _traitsRow, _unitsBox, _detail]) [self addSubview:v];
        _unitsHeight = [_unitsBox.heightAnchor constraintEqualToConstant:10];
        CGFloat L = 16;
        [NSLayoutConstraint activateConstraints:@[
            [_accent.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [_accent.topAnchor constraintEqualToAnchor:self.topAnchor],
            [_accent.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [_accent.widthAnchor constraintEqualToConstant:4],
            [_tierBadge.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:L],
            [_tierBadge.centerYAnchor constraintEqualToAnchor:_title.centerYAnchor],
            [_tierBadge.widthAnchor constraintEqualToConstant:20],
            [_tierBadge.heightAnchor constraintEqualToConstant:20],
            [_title.leadingAnchor constraintEqualToAnchor:_tierBadge.trailingAnchor constant:8],
            [_title.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12],
            [_title.topAnchor constraintEqualToAnchor:self.topAnchor constant:12],
            [_subtitle.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:L],
            [_subtitle.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12],
            [_subtitle.topAnchor constraintEqualToAnchor:_title.bottomAnchor constant:3],
            [_traitsRow.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:L],
            [_traitsRow.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-12],
            [_traitsRow.topAnchor constraintEqualToAnchor:_subtitle.bottomAnchor constant:8],
            [_unitsBox.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:L - 4],
            [_unitsBox.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-10],
            [_unitsBox.topAnchor constraintEqualToAnchor:_traitsRow.bottomAnchor constant:8],
            _unitsHeight,
            [_detail.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:L],
            [_detail.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12],
            [_detail.topAnchor constraintEqualToAnchor:_unitsBox.bottomAnchor constant:6],
            [_detail.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-10],
        ]];
        [self applyFonts];
    }
    return self;
}

- (void)setFontSize:(CGFloat)fontSize { _fontSize = fontSize; [self applyFonts]; _laidOutWidth = 0; [self setNeedsLayout]; }
- (void)setMaxTileSide:(CGFloat)m { _maxTileSide = m; _laidOutWidth = 0; [self setNeedsLayout]; }

- (void)applyFonts {
    _title.font = TFTRoundedFont(MIN(_fontSize, 17), UIFontWeightBold);
    _tierBadge.font = TFTRoundedFont(13, UIFontWeightHeavy);
    _subtitle.font = TFTRoundedFont(12, UIFontWeightMedium);
    _detail.font = TFTRoundedFont(13, UIFontWeightRegular);
}

- (void)showPlaceholder:(NSString *)text {
    _comp = nil;
    _accent.backgroundColor = UIColor.systemGrayColor;
    _tierBadge.text = @"?";
    _tierBadge.backgroundColor = UIColor.systemGrayColor;
    _title.text = text;
    _subtitle.text = @"";
    _detail.text = @"";
    for (UIView *v in _traitsRow.arrangedSubviews) { [_traitsRow removeArrangedSubview:v]; [v removeFromSuperview]; }
    for (UIView *v in _unitsBox.subviews) [v removeFromSuperview];
    _unitsHeight.constant = 0;
}

- (void)showComp:(TFTMetaComp *)comp {
    if (!comp) { [self showPlaceholder:TFTL(@"Chưa chọn đội hình", @"No comp selected")]; return; }
    _comp = comp;
    UIColor *tc = TFTTierColor(comp.tier);
    _accent.backgroundColor = tc;
    _tierBadge.text = comp.tier.length ? comp.tier : @"–";
    _tierBadge.backgroundColor = tc;

    NSMutableAttributedString *tt = [[NSMutableAttributedString alloc] initWithString:comp.name ?: @""];
    if (comp.tag.length) {
        [tt appendAttributedString:[[NSAttributedString alloc] initWithString:@"  "]];
        [tt appendAttributedString:[[NSAttributedString alloc] initWithString:comp.tag
            attributes:@{NSFontAttributeName: TFTRoundedFont(11, UIFontWeightHeavy),
                         NSForegroundColorAttributeName: [UIColor colorWithRed:1 green:0.42 blue:0.72 alpha:1],
                         NSBaselineOffsetAttributeName: @2}]];
    }
    _title.attributedText = tt;

    NSMutableArray *sub = [NSMutableArray array];
    if (comp.levelling.length) [sub addObject:comp.levelling];
    NSString *stats = [comp statsLine];
    if (stats.length) [sub addObject:stats];
    [sub addObject:comp.source];
    _subtitle.text = [sub componentsJoinedByString:@" · "];

    for (UIView *v in _traitsRow.arrangedSubviews) { [_traitsRow removeArrangedSubview:v]; [v removeFromSuperview]; }
    NSUInteger maxT = 9;
    for (NSUInteger i = 0; i < MIN(maxT, comp.traits.count); i++) {
        [_traitsRow addArrangedSubview:[[TFTTraitHexView alloc] initWithTrait:comp.traits[i] side:24]];
    }
    if (comp.traits.count > maxT) {
        UILabel *more = [UILabel new];
        more.text = [NSString stringWithFormat:@"+%lu", (unsigned long)(comp.traits.count - maxT)];
        more.font = TFTRoundedFont(11, UIFontWeightBold);
        more.textColor = [UIColor colorWithWhite:0.6 alpha:1];
        [_traitsRow addArrangedSubview:more];
    }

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
    [self layoutUnitsForBoxWidth:_unitsBox.bounds.size.width];
}

- (void)layoutUnitsForCardWidth:(CGFloat)cardWidth {
    [self layoutUnitsForBoxWidth:cardWidth - 22];
}

// Tướng xếp 1 hàng như lolchess; nếu quá chật (ảnh < 32) thì chia 2 hàng.
- (void)layoutUnitsForBoxWidth:(CGFloat)w {
    if (w <= 0 || w == _laidOutWidth) return;
    _laidOutWidth = w;
    for (UIView *v in _unitsBox.subviews) [v removeFromSuperview];
    NSUInteger n = _comp.units.count;
    if (!n) { _unitsHeight.constant = 0; return; }
    CGFloat gap = 4;
    NSUInteger perRow = n;
    CGFloat side = MIN(_maxTileSide, floor((w - gap * (perRow - 1)) / perRow));
    if (side < 32) {
        perRow = (NSUInteger)ceil(n / 2.0);
        side = MIN(_maxTileSide, floor((w - gap * (perRow - 1)) / perRow));
    }
    CGSize tile = [TFTUnitTile sizeForSide:side fontSize:11];
    NSUInteger rows = (n + perRow - 1) / perRow;
    for (NSUInteger i = 0; i < n; i++) {
        NSUInteger r = i / perRow, c = i % perRow;
        TFTUnitTile *t = [[TFTUnitTile alloc] initWithUnit:_comp.units[i] side:side fontSize:11];
        t.frame = CGRectMake(c * (tile.width + gap), r * (tile.height + 8), tile.width, tile.height);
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
    [_card layoutUnitsForCardWidth:target.width - 24];
    return [super systemLayoutSizeFittingSize:target withHorizontalFittingPriority:h verticalFittingPriority:v];
}
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid {
    if ((self = [super initWithStyle:style reuseIdentifier:rid])) {
        self.backgroundColor = UIColor.clearColor;
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _card = [TFTCompCardView new];
        _card.compact = YES;
        _card.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:_card];
        [NSLayoutConstraint activateConstraints:@[
            [_card.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:12],
            [_card.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-12],
            [_card.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:6],
            [_card.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-6],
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
    self.tableView.backgroundColor = [UIColor colorWithRed:0.06 green:0.06 blue:0.09 alpha:1];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 230;
    [self.tableView registerClass:[TFTCompCell class] forCellReuseIdentifier:@"comp"];
    [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"plain"];

    if (_browse) {
        UIBarButtonItem *lang = [[UIBarButtonItem alloc] initWithTitle:TFTL(@"EN", @"VI") style:UIBarButtonItemStylePlain target:self action:@selector(toggleLanguage)];
        [lang setTitleTextAttributes:@{NSFontAttributeName: TFTRoundedFont(19, UIFontWeightBold)} forState:UIControlStateNormal];
        self.navigationItem.rightBarButtonItem = lang;
    } else {
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
    }

    UISearchController *sc = [[UISearchController alloc] initWithSearchResultsController:nil];
    sc.searchResultsUpdater = self;
    sc.obscuresBackgroundDuringPresentation = NO;
    sc.searchBar.placeholder = TFTL(@"Tìm đội / tướng (vd: Jinx)", @"Search comp / champion (e.g. Jinx)");
    self.navigationItem.searchController = sc;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 96)];
    _seg = [[UISegmentedControl alloc] initWithItems:@[TFTL(@"Tất cả", @"All"), @"Academy", @"lolchess", @"MetaTFT"]];
    _seg.selectedSegmentIndex = 0;
    [_seg setTitleTextAttributes:@{NSFontAttributeName: TFTRoundedFont(MIN(18, _fontSize - 3), UIFontWeightSemibold)} forState:UIControlStateNormal];
    [_seg addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];
    _seg.translatesAutoresizingMaskIntoConstraints = NO;
    _headerLabel = [UILabel new];
    _headerLabel.numberOfLines = 2;
    _headerLabel.font = TFTRoundedFont(MAX(13, _fontSize - 5), UIFontWeightRegular);
    _headerLabel.textColor = UIColor.secondaryLabelColor;
    _headerLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:_seg];
    [header addSubview:_headerLabel];
    [NSLayoutConstraint activateConstraints:@[
        [_seg.topAnchor constraintEqualToAnchor:header.topAnchor constant:6],
        [_seg.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:16],
        [_seg.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-16],
        [_seg.heightAnchor constraintEqualToConstant:38],
        [_headerLabel.topAnchor constraintEqualToAnchor:_seg.bottomAnchor constant:6],
        [_headerLabel.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:18],
        [_headerLabel.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-18],
    ]];
    self.tableView.tableHeaderView = header;

    self.refreshControl = [UIRefreshControl new];
    [self.refreshControl addTarget:self action:@selector(pullRefresh) forControlEvents:UIControlEventValueChanged];

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reload) name:TFTMetaStoreDidUpdateNotification object:nil];
    [self reload];
    [TFTMetaStore.shared refreshIfStale];
}

- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)pullRefresh {
    [TFTMetaStore.shared refreshWithCompletion:^(BOOL ok, NSString *message) {
        (void)ok;
        [self.refreshControl endRefreshing];
        self->_headerLabel.text = message;
    }];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)sc {
    _query = [sc.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].lowercaseString ?: @"";
    [self reload];
}

- (void)reload {
    TFTMetaStore *s = TFTMetaStore.shared;
    NSMutableArray *rows = [NSMutableArray array];
    for (TFTMetaComp *c in s.comps) {
        if (_seg.selectedSegmentIndex == 1 && ![c.source isEqualToString:@"TFT Academy"]) continue;
        if (_seg.selectedSegmentIndex == 2 && ![c.source isEqualToString:@"lolchess"]) continue;
        if (_seg.selectedSegmentIndex == 3 && ![c.source isEqualToString:@"MetaTFT"]) continue;
        if (_query.length) {
            NSString *hay = [[c.name stringByAppendingString:@" "] stringByAppendingString:[c unitsCSV]].lowercaseString;
            if (![hay containsString:_query]) continue;
        }
        [rows addObject:c];
    }
    _rows = rows;
    if (s.isRefreshing) {
        _headerLabel.text = TFTL(@"Đang tải meta mới nhất từ lolchess.gg và MetaTFT…", @"Loading the latest meta from lolchess.gg and MetaTFT…");
    } else {
        _headerLabel.text = [NSString stringWithFormat:TFTL(@"%lu đội · %@%@%@", @"%lu comps · %@%@%@"), (unsigned long)rows.count, [s updatedAgoText],
                             s.patchLabel.length ? @" · " : @"", s.patchLabel];
    }
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }

- (void)tableView:(UITableView *)tv willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section != 0) return;
    cell.alpha = 0;
    cell.transform = CGAffineTransformMakeTranslation(0, 18);
    [UIView animateWithDuration:0.45 delay:MIN(0.25, ip.row * 0.03) usingSpringWithDamping:0.85 initialSpringVelocity:0.3
                        options:UIViewAnimationOptionAllowUserInteraction animations:^{
        cell.alpha = 1;
        cell.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return _rows.count;
    return (_query.length || _browse) ? 0 : tft_comp_count();
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return _rows.count ? nil : TFTL(@"Chưa có dữ liệu — kéo xuống để tải", @"No data yet — pull down to load");
    return (_query.length || _browse) ? nil : TFTL(@"Có sẵn trong app (khi không có mạng)", @"Built-in (offline)");
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 0) {
        TFTCompCell *cell = [tv dequeueReusableCellWithIdentifier:@"comp" forIndexPath:ip];
        TFTMetaComp *c = _rows[ip.row];
        cell.card.fontSize = 16;
        cell.card.maxTileSide = 40;
        [cell.card showComp:c];
        BOOL sel = [c.compId isEqualToString:_selectedId];
        cell.card.layer.borderWidth = sel ? 2.5 : 0;
        cell.card.layer.borderColor = UIColor.systemBlueColor.CGColor;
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
    cell.accessoryType = [pid isEqualToString:_selectedId] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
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
