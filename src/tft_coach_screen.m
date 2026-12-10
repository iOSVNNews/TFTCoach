#import "tft_coach_screen.h"
#import "tft_comp_views.h"
#import "tft_lang.h"

NSString *const TFTFollowCompNotification = @"TFTFollowCompNotification";
NSString *const TFTLevelChangedNotification = @"TFTLevelChangedNotification";
void (^TFTGlobalAskAI)(NSString *, void (^)(NSString *, BOOL)) = nil;
NSInteger TFTGlobalCurrentLevel = 0;
NSString *TFTGlobalStateText = nil;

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
    [p appendString:TFTL(@"Hướng dẫn ngắn gọn cách đánh ở cấp này: giữ vàng hay roll, ưu tiên mua tướng nào, ghép đồ cho ai, xếp ai hàng trước.",
                         @"Answer in English. Briefly explain how to play at this level: save or roll, which units to buy, who gets items, who goes in the frontline.")];
    return p;
}

#pragma mark - HUD model + view

@implementation TFTHUDModel
@end

static void DrawText(NSString *s, CGRect r, UIFont *f, UIColor *c, NSTextAlignment align, NSInteger lines) {
    if (!s.length) return;
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
    ps.alignment = align;
    ps.lineBreakMode = lines == 1 ? NSLineBreakByTruncatingTail : NSLineBreakByWordWrapping;
    NSDictionary *a = @{NSFontAttributeName: f, NSForegroundColorAttributeName: c, NSParagraphStyleAttributeName: ps};
    [s drawWithRect:r options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine attributes:a context:nil];
}

static void DrawHUD(TFTHUDModel *m, CGRect bounds, BOOL pip) {
    CGFloat w = bounds.size.width, h = bounds.size.height;
    [[UIColor colorWithRed:0.05 green:0.07 blue:0.11 alpha:1] setFill];
    [[UIBezierPath bezierPathWithRect:bounds] fill];
    CGFloat p = MAX(8, w * 0.03);
    CGFloat fs = MAX(11, MIN(h / 10.5, w / 24));
    UIFont *bold = [UIFont systemFontOfSize:fs weight:UIFontWeightBold];
    UIFont *med = [UIFont systemFontOfSize:fs * 0.92 weight:UIFontWeightSemibold];
    UIFont *small = [UIFont systemFontOfSize:fs * 0.78 weight:UIFontWeightRegular];
    UIColor *gold = [UIColor colorWithRed:0.97 green:0.80 blue:0.36 alpha:1];
    UIColor *cyan = [UIColor colorWithRed:0.55 green:0.85 blue:1.0 alpha:1];
    UIColor *dim = [UIColor colorWithRed:0.62 green:0.67 blue:0.75 alpha:1];

    CGFloat y = p * 0.8;
    CGFloat lineH = ceil(fs * 1.3);
    NSString *lvl = m.levelText ?: @"";
    if (pip) lvl = [NSString stringWithFormat:@"◀ %@ ▶", lvl];
    CGFloat lvlW = MIN(w * 0.42, [lvl sizeWithAttributes:@{NSFontAttributeName: bold}].width + 4);
    NSString *title = m.tier.length ? [NSString stringWithFormat:@"[%@] %@", m.tier, m.title ?: @""] : (m.title ?: @"");
    DrawText(title, CGRectMake(p, y, w - 2 * p - lvlW - 6, lineH), bold, gold, NSTextAlignmentLeft, 1);
    DrawText(lvl, CGRectMake(w - p - lvlW, y, lvlW, lineH), bold, cyan, NSTextAlignmentRight, 1);
    y += lineH + 2;

    if (m.alert.length) {
        DrawText(m.alert, CGRectMake(p, y, w - 2 * p, lineH), med, m.alertColor ?: UIColor.whiteColor, NSTextAlignmentLeft, 1);
        y += lineH + 4;
    }

    NSArray<TFTMetaUnit *> *units = m.units ?: @[];
    NSUInteger n = MIN(units.count, 11);
    CGFloat footerH = m.footer.length ? ceil(fs * 1.05) : 0;
    CGFloat decisionH = m.decision.length ? lineH * (pip ? 1 : 2) : 0;
    CGFloat avail = h - y - footerH - decisionH - p * 0.6;
    if (n > 0 && avail > 24) {
        CGFloat gap = MAX(3, w * 0.008);
        CGFloat side = floor((w - 2 * p - gap * (n - 1)) / n);
        CGFloat itemSide = floor(side / 3.2);
        CGFloat nameH = side >= 34 ? ceil(fs * 0.72) : 0;
        side = MIN(side, avail - itemSide - nameH - 2);
        itemSide = floor(side / 3.2);
        CGFloat rowW = n * side + (n - 1) * gap;
        CGFloat x = (w - rowW) / 2;
        UIFont *nameFont = [UIFont systemFontOfSize:MAX(8, fs * 0.6) weight:UIFontWeightMedium];
        for (NSUInteger i = 0; i < n; i++) {
            TFTMetaUnit *u = units[i];
            CGRect r = CGRectMake(x, y, side, side);
            UIBezierPath *clip = [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:side * 0.14];
            CGContextRef ctx = UIGraphicsGetCurrentContext();
            CGContextSaveGState(ctx);
            [clip addClip];
            UIImage *img = [TFTImageLoader cachedImageForURL:u.imageURL];
            if (img) {
                CGFloat s = MAX(side / img.size.width, side / img.size.height);
                CGSize sz = CGSizeMake(img.size.width * s, img.size.height * s);
                [img drawInRect:CGRectMake(r.origin.x + (side - sz.width) / 2, r.origin.y + (side - sz.height) / 2, sz.width, sz.height)];
            } else {
                [[UIColor colorWithWhite:0.2 alpha:1] setFill];
                UIRectFill(r);
                DrawText([u.name substringToIndex:MIN((NSUInteger)3, u.name.length)], CGRectInset(r, 2, side * 0.3), small, UIColor.whiteColor, NSTextAlignmentCenter, 1);
            }
            CGContextRestoreGState(ctx);
            clip.lineWidth = MAX(2, side * 0.06);
            [TFTCostColor(u.cost) setStroke];
            [clip stroke];
            if (u.star >= 2) {
                NSString *stars = u.star >= 3 ? @"★★★" : @"★★";
                DrawText(stars, CGRectMake(r.origin.x, r.origin.y + 1, side, side * 0.3), [UIFont systemFontOfSize:MAX(8, side * 0.2) weight:UIFontWeightHeavy],
                         [UIColor colorWithRed:1 green:0.84 blue:0.3 alpha:1], NSTextAlignmentCenter, 1);
            }
            NSUInteger ni = MIN(u.items.count, 3);
            CGFloat ix = r.origin.x + (side - ni * itemSide) / 2;
            for (NSUInteger k = 0; k < ni; k++) {
                UIImage *ii = [TFTImageLoader cachedImageForURL:u.items[k].imageURL];
                CGRect ir = CGRectMake(ix + k * itemSide, CGRectGetMaxY(r) + 1, itemSide - 1, itemSide - 1);
                if (ii) [ii drawInRect:ir];
                else { [[UIColor colorWithWhite:0.3 alpha:1] setFill]; UIRectFill(ir); }
            }
            if (nameH > 0) DrawText(u.name, CGRectMake(r.origin.x - gap / 2, CGRectGetMaxY(r) + itemSide + 1, side + gap, nameH),
                                    nameFont, UIColor.whiteColor, NSTextAlignmentCenter, 1);
            x += side + gap;
        }
        y += side + itemSide + nameH + 6;
    }
    if (m.decision.length) {
        DrawText(m.decision, CGRectMake(p, y, w - 2 * p, decisionH), med, cyan, NSTextAlignmentLeft, pip ? 1 : 2);
        y += decisionH;
    }
    if (m.footer.length) DrawText(m.footer, CGRectMake(p, h - footerH - p * 0.5, w - 2 * p, footerH), small, dim, NSTextAlignmentLeft, 1);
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
        [[self.heightAnchor constraintEqualToAnchor:self.widthAnchor multiplier:0.52] setActive:YES];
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
    _model = model;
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
    UILabel *_tips;
    UIButton *_aiButton;
    UILabel *_aiText;
    UIStackView *_augBox;
    UIStackView *_itemBox;
    UILabel *_noteLabel;
    BOOL _aiBusy;
}

- (instancetype)initWithComp:(TFTMetaComp *)comp fontSize:(CGFloat)fontSize level:(NSInteger)level {
    if ((self = [super init])) {
        _comp = comp;
        _fs = fontSize;
        _level = MIN(10, MAX(5, level));
        _guide = [TFTMetaStore.shared fallbackGuideForComp:comp];
    }
    return self;
}

- (UILabel *)label:(CGFloat)size weight:(UIFontWeight)w color:(UIColor *)c {
    UILabel *l = [UILabel new];
    l.numberOfLines = 0;
    l.font = [UIFont systemFontOfSize:size weight:w];
    l.textColor = c;
    return l;
}

- (UIView *)section:(NSString *)title {
    UILabel *l = [self label:_fs + 1 weight:UIFontWeightHeavy color:UIColor.labelColor];
    l.text = title;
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
    [follow setTitleTextAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:18 weight:UIFontWeightBold]} forState:UIControlStateNormal];
    self.navigationItem.rightBarButtonItem = follow;
    if (self.navigationController.viewControllers.firstObject == self) {
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(closeTapped)];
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
    [card showComp:_comp];
    [_stack addArrangedSubview:card];

    // Theo cấp
    [_stack addArrangedSubview:[self section:TFTL(@"Đội hình theo cấp", @"Board by level")]];
    _levelSeg = [[UISegmentedControl alloc] initWithItems:@[@"Lv5", @"Lv6", @"Lv7", @"Lv8", @"Lv9", @"Lv10"]];
    [_levelSeg setTitleTextAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:MIN(20, _fs - 1) weight:UIFontWeightBold]} forState:UIControlStateNormal];
    [_levelSeg.heightAnchor constraintEqualToConstant:46].active = YES;
    _levelSeg.selectedSegmentIndex = _level - 5;
    [_levelSeg addTarget:self action:@selector(levelChanged) forControlEvents:UIControlEventValueChanged];
    [_stack addArrangedSubview:_levelSeg];
    _levelInfo = [self label:MAX(14, _fs - 3) weight:UIFontWeightSemibold color:UIColor.systemTealColor];
    [_stack addArrangedSubview:_levelInfo];
    _grid = [TFTUnitsGridView new];
    _grid.fontSize = MAX(11, _fs - 7);
    [_stack addArrangedSubview:_grid];

    [_stack addArrangedSubview:[self section:TFTL(@"Cách đánh ở cấp này", @"How to play this level")]];
    _tips = [self label:MAX(14, _fs - 3) weight:UIFontWeightRegular color:UIColor.labelColor];
    [_stack addArrangedSubview:_tips];

    UIButtonConfiguration *ac = [UIButtonConfiguration filledButtonConfiguration];
    ac.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    ac.image = [UIImage systemImageNamed:@"brain.head.profile"];
    ac.imagePadding = 8;
    ac.contentInsets = NSDirectionalEdgeInsetsMake(14, 12, 14, 12);
    _aiButton = [UIButton buttonWithConfiguration:ac primaryAction:nil];
    [_aiButton addTarget:self action:@selector(askAI) forControlEvents:UIControlEventTouchUpInside];
    [_stack addArrangedSubview:_aiButton];
    _aiText = [self label:MAX(14, _fs - 3) weight:UIFontWeightMedium color:UIColor.systemBlueColor];
    [_stack addArrangedSubview:_aiText];

    [_stack addArrangedSubview:[self section:TFTL(@"Lõi gợi ý", @"Recommended augments")]];
    _augBox = [UIStackView new];
    _augBox.axis = UILayoutConstraintAxisVertical;
    _augBox.spacing = 8;
    [_stack addArrangedSubview:_augBox];

    [_stack addArrangedSubview:[self section:TFTL(@"Trang bị chủ lực", @"Core items")]];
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

- (void)closeTapped { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)followTapped:(UIBarButtonItem *)item {
    [NSNotificationCenter.defaultCenter postNotificationName:TFTFollowCompNotification object:_comp];
    item.title = TFTL(@"✓ Đang theo", @"✓ Following");
}

- (void)levelChanged {
    _level = _levelSeg.selectedSegmentIndex + 5;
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

    NSMutableArray *info = [NSMutableArray array];
    NSString *when = _guide.timing[@(_level)];
    if (when.length) [info addObject:[NSString stringWithFormat:TFTL(@"Lên Lv%ld ở vòng %@", @"Hit Lv%ld at %@"), (long)_level, when]];
    if (_guide.rollLevel) [info addObject:[NSString stringWithFormat:TFTL(@"Roll chính ở Lv%ld", @"Main roll at Lv%ld"), (long)_guide.rollLevel]];
    if (_level == _guide.rollLevel) [info addObject:@"🔥"];
    _levelInfo.text = [info componentsJoinedByString:@" · "];
    _tips.text = TFTLevelTips(_comp, _guide, _level);
    _noteLabel.text = _guide.note;

    UIButtonConfiguration *c = _aiButton.configuration;
    c.title = _aiBusy ? TFTL(@"AI đang nghĩ…", @"AI is thinking…") : [NSString stringWithFormat:TFTL(@"Hỏi AI cách đánh Lv%ld", @"Ask AI how to play Lv%ld"), (long)_level];
    c.showsActivityIndicator = _aiBusy;
    c.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *in) {
        NSMutableDictionary *m = [in mutableCopy];
        m[NSFontAttributeName] = [UIFont systemFontOfSize:MIN(21, self->_fs) weight:UIFontWeightBold];
        return m;
    };
    _aiButton.configuration = c;
    [self buildAugments];
}

- (void)buildAugments {
    for (UIView *v in _augBox.arrangedSubviews) { [_augBox removeArrangedSubview:v]; [v removeFromSuperview]; }
    NSArray *augs = _guide.augments;
    if (!augs.count) {
        UILabel *l = [self label:MAX(14, _fs - 4) weight:UIFontWeightRegular color:UIColor.secondaryLabelColor];
        l.text = TFTL(@"Chưa có dữ liệu lõi cho đội này.", @"No augment data for this comp yet.");
        [_augBox addArrangedSubview:l];
        return;
    }
    for (NSUInteger i = 0; i < MIN(augs.count, 8); i++) {
        TFTMetaItem *a = augs[i];
        UIImageView *iv = [UIImageView new];
        iv.contentMode = UIViewContentModeScaleAspectFit;
        iv.layer.cornerRadius = 8;
        iv.clipsToBounds = YES;
        iv.backgroundColor = [UIColor colorWithWhite:0.15 alpha:1];
        [iv.widthAnchor constraintEqualToConstant:46].active = YES;
        [iv.heightAnchor constraintEqualToConstant:46].active = YES;
        [TFTImageLoader loadURL:a.imageURL into:iv];
        UILabel *name = [self label:MAX(15, _fs - 3) weight:UIFontWeightBold color:UIColor.labelColor];
        name.text = a.tier.length ? [NSString stringWithFormat:@"%@  [%@]", a.name, a.tier] : a.name;
        UILabel *desc = [self label:MAX(12, _fs - 7) weight:UIFontWeightRegular color:UIColor.secondaryLabelColor];
        NSString *d = [a.desc stringByReplacingOccurrencesOfString:@"<br>" withString:@" "];
        NSRegularExpression *tags = [NSRegularExpression regularExpressionWithPattern:@"<[^>]+>" options:0 error:nil];
        d = [tags stringByReplacingMatchesInString:d ?: @"" options:0 range:NSMakeRange(0, d.length) withTemplate:@"?"];
        desc.text = d;
        desc.numberOfLines = 3;
        UIStackView *txt = [[UIStackView alloc] initWithArrangedSubviews:@[name, desc]];
        txt.axis = UILayoutConstraintAxisVertical;
        txt.spacing = 2;
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[iv, txt]];
        row.spacing = 10;
        row.alignment = UIStackViewAlignmentTop;
        [_augBox addArrangedSubview:row];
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

#pragma mark - Floating bubble

@implementation TFTFloatingBubble {
    CGPoint _start;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:CGRectMake(0, 0, 64, 64)])) {
        self.backgroundColor = [UIColor colorWithRed:0.12 green:0.42 blue:0.95 alpha:0.92];
        self.layer.cornerRadius = 32;
        self.layer.borderWidth = 2;
        self.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.85].CGColor;
        self.layer.shadowColor = UIColor.blackColor.CGColor;
        self.layer.shadowOpacity = 0.35;
        self.layer.shadowRadius = 6;
        self.layer.shadowOffset = CGSizeMake(0, 3);
        UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"sparkles"
                                                                       withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:28 weight:UIImageSymbolWeightBold]]];
        icon.tintColor = UIColor.whiteColor;
        icon.center = CGPointMake(32, 32);
        [self addSubview:icon];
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
    [UIView animateWithDuration:0.08 animations:^{ self.transform = CGAffineTransformMakeScale(0.9, 0.9); }
                     completion:^(BOOL f) { self.transform = CGAffineTransformIdentity; }];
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
