#import "tft_hud_overlay.h"

@implementation TFTCoachHUDView {
    UILabel *_label;
    UIView *_cover;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _hudFontSize = 12.5;
        self.backgroundColor = UIColor.blackColor;
        self.layer.cornerRadius = 12.0;
        // Lớp phủ đặc che lớp video PiP (nằm bên dưới) để không bị chữ chồng chữ.
        _cover = [[UIView alloc] initWithFrame:self.bounds];
        _cover.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _cover.backgroundColor = [UIColor colorWithRed:0.06 green:0.08 blue:0.12 alpha:1.0];
        _cover.userInteractionEnabled = NO;
        [self addSubview:_cover];
        self.layer.borderWidth = 1.0;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
        self.clipsToBounds = YES;

        _label = [UILabel new];
        _label.numberOfLines = 0;
        _label.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_label];

        [NSLayoutConstraint activateConstraints:@[
            [_label.topAnchor constraintEqualToAnchor:self.topAnchor constant:9.0],
            [_label.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-9.0],
            [_label.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:11.0],
            [_label.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-11.0],
        ]];
    }
    return self;
}

+ (void)colorizeLPNumbersIn:(NSMutableAttributedString *)attr range:(NSRange)lineRange {
    NSString *s = attr.string;
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"(?<=\\s)([+-]\\d+|±0)(?=\\s|$)"
                                                                       options:0
                                                                         error:nil];
    [re enumerateMatchesInString:s options:0 range:lineRange usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags flags, BOOL *stop) {
        (void)flags; (void)stop;
        NSString *tok = [s substringWithRange:m.range];
        UIColor *col = [UIColor colorWithRed:0.65 green:0.70 blue:0.78 alpha:1.0];
        if ([tok hasPrefix:@"+"]) col = [UIColor colorWithRed:0.35 green:0.88 blue:0.55 alpha:1.0];
        else if ([tok hasPrefix:@"-"]) col = [UIColor colorWithRed:0.97 green:0.45 blue:0.45 alpha:1.0];
        [attr addAttribute:NSForegroundColorAttributeName value:col range:m.range];
    }];
}

+ (NSAttributedString *)styledHUDFromText:(NSString *)hudText fontSize:(CGFloat)fontSize {
    if (!hudText) hudText = @"";
    NSMutableAttributedString *out = [NSMutableAttributedString new];
    NSArray<NSString *> *lines = [hudText componentsSeparatedByString:@"\n"];

    UIFont *reg = [UIFont monospacedDigitSystemFontOfSize:fontSize weight:UIFontWeightRegular];
    UIFont *med = [UIFont monospacedDigitSystemFontOfSize:fontSize weight:UIFontWeightMedium];
    UIFont *bold = [UIFont monospacedDigitSystemFontOfSize:fontSize + 0.5 weight:UIFontWeightSemibold];

    UIColor *gold = [UIColor colorWithRed:0.96 green:0.78 blue:0.35 alpha:1.0];
    UIColor *muted = [UIColor colorWithRed:0.72 green:0.77 blue:0.84 alpha:1.0];
    UIColor *dim = [UIColor colorWithRed:0.60 green:0.66 blue:0.74 alpha:1.0];
    UIColor *cyanThink = [UIColor colorWithRed:0.49 green:0.83 blue:0.99 alpha:1.0];
    UIColor *cyanDecision = [UIColor colorWithRed:0.75 green:0.92 blue:1.00 alpha:1.0];

    NSMutableParagraphStyle *para = [NSMutableParagraphStyle new];
    para.lineSpacing = 2.5;
    para.paragraphSpacing = 1.5;

    for (NSUInteger i = 0; i < lines.count; i++) {
        NSString *line = lines[i];
        NSString *withNL = (i + 1 < lines.count) ? [line stringByAppendingString:@"\n"] : line;

        UIColor *col = muted;
        UIFont *f = reg;
        BOOL colorLP = NO;

        if (i == 0) {
            col = gold;
            f = bold;
            colorLP = YES;
        } else if ([line hasPrefix:@"#"]) {
            col = dim;
            f = reg;
            colorLP = YES;
        } else if ([line hasPrefix:@"Model #"]) {
            col = [UIColor colorWithRed:0.58 green:0.77 blue:0.96 alpha:1.0];
            f = med;
        } else if ([line hasPrefix:@"⚠️"] || [line hasPrefix:@"🔥"]) {
            col = [UIColor colorWithRed:1.00 green:0.56 blue:0.32 alpha:1.0];
            f = bold;
        } else if ([line hasPrefix:@"💰"]) {
            col = [UIColor colorWithRed:0.35 green:0.88 blue:0.55 alpha:1.0];
            f = bold;
        } else if ([line hasPrefix:@"⬆️"]) {
            col = [UIColor colorWithRed:0.45 green:0.72 blue:1.00 alpha:1.0];
            f = bold;
        } else if ([line hasPrefix:@"🎯"] || [line hasPrefix:@"Đội mẫu:"]) {
            col = gold;
            f = med;
        } else if ([line hasPrefix:@"LLM local:"]) {
            col = dim;
            f = reg;
        } else if ([line hasPrefix:@"Qwen nghĩ:"]) {
            col = cyanThink;
            f = reg;
        } else if ([line containsString:@"Qwen:"]) {
            col = cyanDecision;
            f = med;
        } else if ([line hasPrefix:@"Nhịp:"] || [line containsString:@"thắng vòng"]) {
            col = muted;
            f = reg;
        }

        NSMutableAttributedString *seg = [[NSMutableAttributedString alloc] initWithString:withNL attributes:@{
            NSFontAttributeName: f,
            NSForegroundColorAttributeName: col,
            NSParagraphStyleAttributeName: para,
        }];
        if (colorLP) {
            [self colorizeLPNumbersIn:seg range:NSMakeRange(0, line.length)];
        }
        [out appendAttributedString:seg];
    }
    return out;
}

- (void)updateWithHUDText:(NSString *)hudText {
    _hudText = [hudText copy] ?: @"";
    _label.attributedText = [TFTCoachHUDView styledHUDFromText:_hudText fontSize:_hudFontSize];
}

- (void)setHudFontSize:(CGFloat)hudFontSize {
    _hudFontSize = hudFontSize;
    if (_hudText.length) {
        _label.attributedText = [TFTCoachHUDView styledHUDFromText:_hudText fontSize:_hudFontSize];
    }
}

- (UIImage *)renderHUDImageWithSize:(CGSize)size {
    if (size.width < 64) size.width = 480;
    if (size.height < 64) size.height = 270;

    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.scale = 1.0;
    fmt.opaque = YES;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt];
    NSUInteger lines = MAX((NSUInteger)1, [_hudText ?: @"" componentsSeparatedByString:@"\n"].count);
    CGFloat fs = MIN((size.height - 24.0) / (lines * 1.45), size.width / 26.0);
    NSAttributedString *attr = [TFTCoachHUDView styledHUDFromText:_hudText ?: @"" fontSize:MAX(12.0, fs)];

    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [[UIColor colorWithRed:0.06 green:0.08 blue:0.12 alpha:1.0] setFill];
        [ctx fillRect:CGRectMake(0, 0, size.width, size.height)];

        CGRect textRect = CGRectInset(CGRectMake(0, 0, size.width, size.height), 14.0, 12.0);
        [attr drawWithRect:textRect
                   options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine
                   context:nil];
    }];
}

@end
