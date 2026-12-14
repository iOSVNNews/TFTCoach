#import "tft_item_vision.h"

static const int kN = 16;   // mẫu 16×16 RGB

// Vector màu 16×16 (đã trừ màu trung bình từng kênh để bớt lệch sáng tối) từ một vùng của ảnh.
// Trả về NO nếu ô gần như trơn/rỗng (phương sai màu quá thấp) để tránh ô trống nhận nhầm thành đồ tối màu.
static BOOL FingerprintVar(CGImageRef img, CGRect r, float *out, float *outVar) {
    if (!img || r.size.width < 4 || r.size.height < 4) return NO;
    CGImageRef crop = CGImageCreateWithImageInRect(img, r);
    if (!crop) return NO;
    uint8_t px[kN * kN * 4];
    memset(px, 0, sizeof px);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, kN, kN, 8, kN * 4, cs, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) { CGImageRelease(crop); return NO; }
    CGContextSetInterpolationQuality(ctx, kCGInterpolationMedium);
    CGContextDrawImage(ctx, CGRectMake(0, 0, kN, kN), crop);
    CGContextRelease(ctx);
    CGImageRelease(crop);
    float mean[3] = {0, 0, 0};
    for (int i = 0; i < kN * kN; i++) for (int c = 0; c < 3; c++) mean[c] += px[i * 4 + c];
    for (int c = 0; c < 3; c++) mean[c] /= kN * kN;
    float var = 0;
    for (int i = 0; i < kN * kN; i++) for (int c = 0; c < 3; c++) {
        float v = px[i * 4 + c];
        float d = v - mean[c];
        var += d * d;
        out[i * 3 + c] = v - mean[c] * 0.6f;
    }
    if (outVar) *outVar = var / (kN * kN * 3);
    return YES;
}

static BOOL Fingerprint(CGImageRef img, CGRect r, float *out) {
    return FingerprintVar(img, r, out, NULL);
}

static float Dist(const float *a, const float *b) {
    float s = 0;
    for (int i = 0; i < kN * kN * 3; i++) { float d = a[i] - b[i]; s += d * d; }
    return s / (kN * kN * 3);
}

@interface TFTItemTemplate : NSObject
@property (nonatomic, strong) TFTMetaItem *item;
@property (nonatomic, copy) NSString *group;
@property (nonatomic) NSData *vec;   // float[kN*kN*3]
@end
@implementation TFTItemTemplate
@end

@implementation TFTItemVision {
    NSMutableArray<TFTItemTemplate *> *_templates;
    dispatch_queue_t _q;
    BOOL _preparing;
    NSString *_preparedSig;
}

+ (instancetype)shared {
    static TFTItemVision *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [TFTItemVision new]; });
    return s;
}

- (instancetype)init {
    if ((self = [super init])) {
        _templates = [NSMutableArray array];
        _q = dispatch_queue_create("tft.vision", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (BOOL)ready { return _templates.count >= 9; }

- (NSURL *)cacheURLFor:(NSString *)url {
    NSURL *dir = [[NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"itemicons"];
    [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *name = [NSString stringWithFormat:@"%lu.png", (unsigned long)url.hash];
    return [dir URLByAppendingPathComponent:name];
}

- (void)prepare {
    if (_preparing) return;
    NSDictionary *cat = [TFTMetaStore.shared itemCatalog];
    NSUInteger total = 0;
    for (NSString *g in cat) total += [cat[g] count];
    NSString *sig = [NSString stringWithFormat:@"%lu", (unsigned long)total];
    if (!total || [sig isEqualToString:_preparedSig]) return;
    _preparing = YES;
    dispatch_async(_q, ^{
        NSMutableArray *tpl = [NSMutableArray array];
        dispatch_group_t grp = dispatch_group_create();
        NSLock *lock = [NSLock new];
        for (NSString *g in @[@"component", @"normal", @"radiant", @"artifact", @"emblem"]) {
            for (TFTMetaItem *it in cat[g]) {
                if (!it.imageURL.length) continue;
                NSURL *cache = [self cacheURLFor:it.imageURL];
                void (^build)(NSData *) = ^(NSData *data) {
                    UIImage *im = data ? [UIImage imageWithData:data] : nil;
                    if (!im.CGImage) return;
                    float v[kN * kN * 3];
                    CGImageRef cg = im.CGImage;
                    CGFloat w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
                    if (!Fingerprint(cg, CGRectMake(w * 0.06, h * 0.06, w * 0.88, h * 0.88), v)) return;
                    TFTItemTemplate *t = [TFTItemTemplate new];
                    t.item = it; t.group = g; t.vec = [NSData dataWithBytes:v length:sizeof v];
                    [lock lock]; [tpl addObject:t]; [lock unlock];
                };
                NSData *have = [NSData dataWithContentsOfURL:cache];
                if (have) { build(have); continue; }
                dispatch_group_enter(grp);
                [[NSURLSession.sharedSession dataTaskWithURL:[NSURL URLWithString:it.imageURL] completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
                    if (d.length > 200 && [(NSHTTPURLResponse *)r statusCode] == 200) { [d writeToURL:cache atomically:YES]; build(d); }
                    dispatch_group_leave(grp);
                }] resume];
            }
        }
        dispatch_group_wait(grp, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(60 * NSEC_PER_SEC)));
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_templates = tpl;
            self->_preparing = NO;
            if (tpl.count >= 9) self->_preparedSig = sig;
        });
    });
}

// Ô đồ: 2 cột (x giữa 0.080 và 0.125 màn hình), tối đa 6 hàng (y giữa từ trên 0.168 + k·0.097), cạnh ~0.076 chiều cao.
- (NSArray<NSDictionary *> *)recognizeBench:(UIImage *)bench {
    NSArray *tpl = _templates;
    CGImageRef cg = bench.CGImage;
    if (!cg || tpl.count < 9) return @[];
    CGFloat W = CGImageGetWidth(cg), H = CGImageGetHeight(cg);
    const CGFloat rx = 0.050, rw = 0.105, ry = 0.10, rh = 0.64;   // vùng ảnh trên màn hình
    CGFloat slotH = 0.076 / rh * H;
    NSMutableArray *out = [NSMutableArray array];
    NSArray *cols = @[@0.080, @0.125];
    for (NSUInteger c = 0; c < cols.count; c++) {
        for (int k = 0; k < 6; k++) {
            CGFloat cx = ([cols[c] doubleValue] - rx) / rw * W;
            CGFloat cy = (0.168 + k * 0.097 - ry) / rh * H;
            CGFloat side = slotH * 0.74;   // bỏ viền vàng của ô
            CGRect r = CGRectMake(cx - side / 2, cy - side / 2, side, side);
            if (CGRectGetMaxX(r) > W || CGRectGetMaxY(r) > H || r.origin.x < 0 || r.origin.y < 0) continue;
            float v[kN * kN * 3]; float patchVar = 0;
            if (!FingerprintVar(cg, r, v, &patchVar) || patchVar < 120.0f) continue;
            float best = 1e9, second = 1e9; TFTItemTemplate *bt = nil;
            for (TFTItemTemplate *t in tpl) {
                float d = Dist(v, (const float *)t.vec.bytes);
                if (d < best) { second = best; best = d; bt = t; } else if (d < second) second = d;
            }
            // chỉ nhận khi đủ giống và rõ ràng hơn hẳn món đứng thứ hai
            if (bt && best < 1900 && best < second * 0.86)
                [out addObject:@{@"item": bt.item, @"group": bt.group, @"col": @(c), @"row": @(k), @"dist": @(best)}];
        }
    }
    return out;
}

- (void)recognizeBenchData:(NSData *)jpegData completion:(void (^)(NSArray<NSDictionary *> *))done {
    if (!jpegData.length) { dispatch_async(dispatch_get_main_queue(), ^{ done(@[]); }); return; }
    dispatch_async(_q, ^{
        UIImage *img = [UIImage imageWithData:jpegData];
        NSArray *res = img ? [self recognizeBench:img] : @[];
        dispatch_async(dispatch_get_main_queue(), ^{ done(res); });
    });
}
@end
