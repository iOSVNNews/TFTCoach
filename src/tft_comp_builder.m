#import "tft_comp_builder.h"
#import "tft_comp_views.h"
#import "tft_coach_screen.h"
#import "tft_lang.h"

#pragma mark - Lưới tự xuống dòng

@interface TFTWrapView : UIView
@property (nonatomic) CGFloat tileW, tileH, gap;
@end

@implementation TFTWrapView
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat W = self.bounds.size.width;
    NSInteger cols = MAX(1, (NSInteger)floor((W + _gap) / (_tileW + _gap)));
    CGFloat realGap = cols > 1 ? (W - cols * _tileW) / (cols - 1) : 0;
    NSInteger i = 0;
    for (UIView *v in self.subviews) {
        NSInteger r = i / cols, c = i % cols;
        v.frame = CGRectMake(c * (_tileW + realGap), r * (_tileH + _gap), _tileW, _tileH);
        i++;
    }
    [self invalidateIntrinsicContentSize];
}
- (CGSize)intrinsicContentSize {
    CGFloat W = self.bounds.size.width > 0 ? self.bounds.size.width : 340;
    NSInteger cols = MAX(1, (NSInteger)floor((W + _gap) / (_tileW + _gap)));
    NSInteger rows = (self.subviews.count + cols - 1) / cols;
    return CGSizeMake(UIViewNoIntrinsicMetric, rows ? rows * _tileH + (rows - 1) * _gap : 1);
}
@end

#pragma mark - Ô ảnh (tướng / trang bị)

@interface TFTPickTile : UIControl
@property (nonatomic, strong) UIImageView *image;
@property (nonatomic, strong) UILabel *title;
@property (nonatomic, strong) UIStackView *itemsRow;
@property (nonatomic, copy) NSString *key;
@property (nonatomic) BOOL picked;
- (void)setLocked:(BOOL)locked;
@end

@implementation TFTPickTile
- (instancetype)initWithURL:(NSString *)url title:(NSString *)title border:(UIColor *)border side:(CGFloat)side {
    if ((self = [super initWithFrame:CGRectZero])) {
        _image = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, side, side)];
        _image.contentMode = UIViewContentModeScaleAspectFill;
        _image.clipsToBounds = YES;
        _image.layer.cornerRadius = 10;
        _image.layer.cornerCurve = kCACornerCurveContinuous;
        _image.layer.borderWidth = 2;
        _image.layer.borderColor = border.CGColor;
        _image.backgroundColor = [UIColor colorWithWhite:1 alpha:0.06];
        _image.userInteractionEnabled = NO;
        [TFTImageLoader loadURL:url into:_image];
        [self addSubview:_image];
        _title = [[UILabel alloc] initWithFrame:CGRectMake(-4, side + 2, side + 8, 16)];
        _title.text = title;
        _title.font = TFTRoundedFont(11, UIFontWeightSemibold);
        _title.textColor = [UIColor colorWithWhite:0.85 alpha:1];
        _title.textAlignment = NSTextAlignmentCenter;
        _title.adjustsFontSizeToFitWidth = YES;
        _title.minimumScaleFactor = 0.7;
        [self addSubview:_title];
        _itemsRow = [UIStackView new];
        _itemsRow.spacing = 1;
        _itemsRow.frame = CGRectMake(2, side - 15, side - 4, 14);
        _itemsRow.userInteractionEnabled = NO;
        [self addSubview:_itemsRow];
        TFTAddPressAnimation(self);
    }
    return self;
}
- (void)setLocked:(BOOL)locked {
    if (!locked) return;
    CGFloat side = _image.bounds.size.width;
    UIImageView *lk = [[UIImageView alloc] initWithFrame:CGRectMake(side - 17, -3, 20, 20)];
    lk.image = TFTBadgeIcon(@"lock.fill", [UIColor colorWithRed:1.0 green:0.38 blue:0.55 alpha:1], 40);
    lk.userInteractionEnabled = NO;
    [self addSubview:lk];
}

- (void)setPicked:(BOOL)picked {
    _picked = picked;
    _image.alpha = picked ? 0.35 : 1;
    _title.textColor = picked ? [UIColor colorWithRed:0.98 green:0.82 blue:0.36 alpha:1] : [UIColor colorWithWhite:0.85 alpha:1];
}
- (void)setItems:(NSArray<TFTMetaItem *> *)items {
    for (UIView *v in _itemsRow.arrangedSubviews) { [_itemsRow removeArrangedSubview:v]; [v removeFromSuperview]; }
    for (TFTMetaItem *it in items) {
        UIImageView *iv = [UIImageView new];
        iv.layer.cornerRadius = 3;
        iv.clipsToBounds = YES;
        iv.layer.borderWidth = 0.5;
        iv.layer.borderColor = [UIColor colorWithWhite:0 alpha:0.6].CGColor;
        [iv.widthAnchor constraintEqualToConstant:14].active = YES;
        [iv.heightAnchor constraintEqualToConstant:14].active = YES;
        [TFTImageLoader loadURL:it.imageURL into:iv];
        [_itemsRow addArrangedSubview:iv];
    }
}
@end

static UIColor *BGColor(void) { return [UIColor colorWithRed:0.06 green:0.06 blue:0.09 alpha:1]; }

static UILabel *Section(NSString *t) {
    UILabel *l = [UILabel new];
    l.text = t;
    l.font = TFTRoundedFont(17, UIFontWeightBold);
    l.textColor = UIColor.whiteColor;
    return l;
}

static UIButton *Pill(NSString *title, NSString *symbol, UIColor *color, id target, SEL sel) {
    UIButtonConfiguration *c = [UIButtonConfiguration filledButtonConfiguration];
    c.title = title;
    c.image = TFTBadgeIcon(symbol, [color colorWithAlphaComponent:1], 26);
    c.imagePadding = 8;
    c.baseBackgroundColor = color;
    c.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    c.contentInsets = NSDirectionalEdgeInsetsMake(13, 12, 13, 12);
    c.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *in) {
        NSMutableDictionary *m = [in mutableCopy];
        m[NSFontAttributeName] = TFTRoundedFont(16, UIFontWeightBold);
        return m;
    };
    UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:nil];
    [b addTarget:target action:sel forControlEvents:UIControlEventTouchUpInside];
    TFTAddPressAnimation(b);
    return b;
}


#pragma mark - Bàn cờ kéo thả

// Bàn 4×7 ô lục giác (hàng 0 ở trên = hàng đầu). Tướng là ảnh cắt lục giác, có 3 ô đồ nhỏ.
@interface TFTBuilderBoardView : UIView
@property (nonatomic, copy) NSArray<TFTMetaUnit *> *units;
- (CGPoint)centerOfCell:(NSInteger)cell;
- (NSInteger)cellAtPoint:(CGPoint)p;            // -1 nếu ngoài bàn
- (nullable TFTMetaUnit *)unitAtCell:(NSInteger)cell;
@property (nonatomic) NSInteger highlightCell;  // ô đang được kéo tới
@end

@implementation TFTBuilderBoardView {
    NSMutableArray<UIView *> *_unitViews;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor colorWithWhite:1 alpha:0.03];
        self.layer.cornerRadius = 14;
        self.contentMode = UIViewContentModeRedraw;
        _highlightCell = -1;
        _unitViews = [NSMutableArray array];
    }
    return self;
}

- (CGFloat)hexW { return self.bounds.size.width / 7.6; }
- (CGFloat)hexH { return [self hexW] * 1.1547; }

- (CGPoint)centerOfCell:(NSInteger)cell {
    NSInteger r = cell / 7, c = cell % 7;
    CGFloat w = [self hexW], h = [self hexH];
    CGFloat ox = (self.bounds.size.width - w * 7.5) / 2;
    return CGPointMake(ox + w * (c + 0.5 + (r % 2 ? 0.5 : 0)), h * 0.55 + r * h * 0.76);
}

- (CGSize)intrinsicContentSize {
    CGFloat W = self.bounds.size.width > 0 ? self.bounds.size.width : 340;
    CGFloat h = W / 7.6 * 1.1547;
    return CGSizeMake(UIViewNoIntrinsicMetric, h * 1.1 + 3 * h * 0.76);
}

- (void)layoutSubviews { [super layoutSubviews]; [self invalidateIntrinsicContentSize]; [self rebuildUnits]; [self setNeedsDisplay]; }

static UIBezierPath *HexPath(CGPoint c, CGFloat r) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    for (int k = 0; k < 6; k++) {
        CGFloat a = M_PI / 180.0 * (60 * k - 90);
        CGPoint pt = CGPointMake(c.x + r * cos(a), c.y + r * sin(a));
        if (k == 0) [p moveToPoint:pt]; else [p addLineToPoint:pt];
    }
    [p closePath];
    return p;
}

- (void)drawRect:(CGRect)rect {
    CGFloat r = [self hexH] / 2 * 0.94;
    for (NSInteger i = 0; i < 28; i++) {
        UIBezierPath *p = HexPath([self centerOfCell:i], r);
        BOOL hi = i == _highlightCell;
        [(hi ? [UIColor colorWithRed:0.98 green:0.82 blue:0.36 alpha:0.30] : [UIColor colorWithWhite:1 alpha:i < 14 ? 0.06 : 0.04]) setFill];
        [p fill];
        [(hi ? [UIColor colorWithRed:0.98 green:0.82 blue:0.36 alpha:1] : [UIColor colorWithWhite:1 alpha:0.12]) setStroke];
        p.lineWidth = hi ? 2 : 1;
        [p stroke];
    }
}

- (void)setHighlightCell:(NSInteger)c { if (c != _highlightCell) { _highlightCell = c; [self setNeedsDisplay]; } }

- (void)setUnits:(NSArray<TFTMetaUnit *> *)units { _units = [units copy]; [self rebuildUnits]; }

- (void)rebuildUnits {
    for (UIView *v in _unitViews) [v removeFromSuperview];
    [_unitViews removeAllObjects];
    if (self.bounds.size.width <= 0) return;
    CGFloat r = [self hexH] / 2 * 0.94;
    for (TFTMetaUnit *u in _units) {
        if (u.pos < 0 || u.pos > 27) continue;
        CGPoint c = [self centerOfCell:u.pos];
        UIView *holder = [[UIView alloc] initWithFrame:CGRectMake(c.x - r, c.y - r, 2 * r, 2 * r)];
        holder.userInteractionEnabled = NO;
        UIImageView *iv = [[UIImageView alloc] initWithFrame:holder.bounds];
        iv.contentMode = UIViewContentModeScaleAspectFill;
        CAShapeLayer *mask = [CAShapeLayer layer];
        mask.path = HexPath(CGPointMake(r, r), r).CGPath;
        iv.layer.mask = mask;
        [TFTImageLoader loadURL:u.imageURL into:iv];
        [holder addSubview:iv];
        CAShapeLayer *border = [CAShapeLayer layer];
        border.path = HexPath(CGPointMake(r, r), r - 1).CGPath;
        border.fillColor = UIColor.clearColor.CGColor;
        border.strokeColor = TFTCostColor(u.cost).CGColor;
        border.lineWidth = 2.5;
        [holder.layer addSublayer:border];
        UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(-6, 2 * r - 13, 2 * r + 12, 13)];
        name.text = u.name;
        name.font = TFTRoundedFont(MAX(8, r * 0.3), UIFontWeightBold);
        name.textColor = UIColor.whiteColor;
        name.textAlignment = NSTextAlignmentCenter;
        name.shadowColor = UIColor.blackColor;
        name.shadowOffset = CGSizeMake(0, 1);
        name.adjustsFontSizeToFitWidth = YES;
        [holder addSubview:name];
        CGFloat isz = MAX(10, r * 0.46);
        for (NSUInteger k = 0; k < MIN(3, u.items.count); k++) {
            UIImageView *it = [[UIImageView alloc] initWithFrame:CGRectMake(r - 1.5 * isz + k * isz, -isz * 0.35, isz - 1, isz - 1)];
            it.layer.cornerRadius = 3;
            it.layer.borderWidth = 0.8;
            it.layer.borderColor = [UIColor colorWithWhite:0 alpha:0.7].CGColor;
            it.clipsToBounds = YES;
            [TFTImageLoader loadURL:u.items[k].imageURL into:it];
            [holder addSubview:it];
        }
        [self addSubview:holder];
        [_unitViews addObject:holder];
    }
}

- (NSInteger)cellAtPoint:(CGPoint)p {
    if (!CGRectContainsPoint(CGRectInset(self.bounds, -6, -6), p)) return -1;
    NSInteger best = -1; CGFloat bd = CGFLOAT_MAX;
    for (NSInteger i = 0; i < 28; i++) {
        CGPoint c = [self centerOfCell:i];
        CGFloat d = hypot(c.x - p.x, c.y - p.y);
        if (d < bd) { bd = d; best = i; }
    }
    return bd <= [self hexW] * 0.75 ? best : -1;
}

- (TFTMetaUnit *)unitAtCell:(NSInteger)cell {
    for (TFTMetaUnit *u in _units) if (u.pos == cell) return u;
    return nil;
}
@end

#pragma mark - Chọn lõi

@interface TFTAugmentPickerViewController : UIViewController
@property (nonatomic, copy) void (^onDone)(NSArray<NSDictionary *> *augs);   // @{name, key}
- (instancetype)initWithPicked:(NSArray<NSDictionary *> *)picked;
@end

@implementation TFTAugmentPickerViewController {
    NSMutableArray<NSDictionary *> *_picked;
    UISegmentedControl *_seg;
    UITextField *_search;
    UIStackView *_list, *_current;
}

- (instancetype)initWithPicked:(NSArray<NSDictionary *> *)picked {
    if ((self = [super init])) _picked = [picked mutableCopy] ?: [NSMutableArray array];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = BGColor();
    self.title = TFTL(@"Chọn lõi", @"Pick augments");
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:TFTL(@"Xong", @"Done") style:UIBarButtonItemStyleDone target:self action:@selector(done)];
    UIScrollView *sv = [UIScrollView new];
    sv.translatesAutoresizingMaskIntoConstraints = NO;
    sv.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [self.view addSubview:sv];
    UIStackView *st = [UIStackView new];
    st.axis = UILayoutConstraintAxisVertical;
    st.spacing = 10;
    st.translatesAutoresizingMaskIntoConstraints = NO;
    [sv addSubview:st];
    [NSLayoutConstraint activateConstraints:@[
        [sv.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [sv.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [sv.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [sv.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [st.topAnchor constraintEqualToAnchor:sv.contentLayoutGuide.topAnchor constant:12],
        [st.bottomAnchor constraintEqualToAnchor:sv.contentLayoutGuide.bottomAnchor constant:-24],
        [st.leadingAnchor constraintEqualToAnchor:sv.frameLayoutGuide.leadingAnchor constant:16],
        [st.trailingAnchor constraintEqualToAnchor:sv.frameLayoutGuide.trailingAnchor constant:-16],
    ]];
    [st addArrangedSubview:Section(TFTL(@"Đã chọn (tối đa 3)", @"Picked (max 3)"))];
    _current = [UIStackView new];
    _current.axis = UILayoutConstraintAxisVertical;
    _current.spacing = 6;
    [st addArrangedSubview:_current];
    _seg = [[UISegmentedControl alloc] initWithItems:@[TFTL(@"Kim cương", @"Prismatic"), TFTL(@"Vàng", @"Gold"), TFTL(@"Bạc", @"Silver")]];
    _seg.selectedSegmentIndex = 0;
    [_seg addTarget:self action:@selector(reloadList) forControlEvents:UIControlEventValueChanged];
    [st addArrangedSubview:_seg];
    _search = [UITextField new];
    _search.placeholder = TFTL(@"Tìm lõi…", @"Search augments…");
    _search.font = TFTRoundedFont(15, UIFontWeightRegular);
    _search.textColor = UIColor.whiteColor;
    _search.backgroundColor = [UIColor colorWithWhite:1 alpha:0.06];
    _search.layer.cornerRadius = 10;
    _search.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 10)];
    _search.leftViewMode = UITextFieldViewModeAlways;
    _search.clearButtonMode = UITextFieldViewModeWhileEditing;
    [_search addTarget:self action:@selector(reloadList) forControlEvents:UIControlEventEditingChanged];
    [_search.heightAnchor constraintEqualToConstant:40].active = YES;
    [st addArrangedSubview:_search];
    _list = [UIStackView new];
    _list.axis = UILayoutConstraintAxisVertical;
    _list.spacing = 6;
    [st addArrangedSubview:_list];
    [self reloadCurrent];
    [self reloadList];
    [TFTMetaStore.shared ensureLookup:^{ [self reloadList]; }];
}

static NSInteger TierRank(NSString *t) {
    NSString *u = t.uppercaseString;
    return [u hasPrefix:@"S"] ? 0 : [u hasPrefix:@"A"] ? 1 : [u hasPrefix:@"B"] ? 2 : [u hasPrefix:@"C"] ? 3 : [u hasPrefix:@"D"] ? 4 : 5;
}

- (UIControl *)rowFor:(NSDictionary *)a picked:(BOOL)picked {
    UIControl *row = [UIControl new];
    row.backgroundColor = picked ? [UIColor colorWithRed:0.55 green:0.35 blue:0.95 alpha:0.25] : [UIColor colorWithWhite:1 alpha:0.05];
    row.layer.cornerRadius = 10;
    [row.heightAnchor constraintGreaterThanOrEqualToConstant:52].active = YES;
    UIImageView *iv = [UIImageView new];
    iv.translatesAutoresizingMaskIntoConstraints = NO;
    iv.layer.cornerRadius = 6;
    iv.clipsToBounds = YES;
    iv.userInteractionEnabled = NO;
    NSString *api = [a[@"api"] length] ? a[@"api"] : a[@"key"];
    [TFTImageLoader loadURL:[NSString stringWithFormat:@"https://cdn.metatft.com/file/metatft/augments/%@.png", [api lowercaseString]] into:iv];
    UILabel *name = [UILabel new];
    name.translatesAutoresizingMaskIntoConstraints = NO;
    name.text = a[@"name"];
    name.font = TFTRoundedFont(15, UIFontWeightSemibold);
    name.textColor = UIColor.whiteColor;
    UILabel *tier = [UILabel new];
    tier.translatesAutoresizingMaskIntoConstraints = NO;
    tier.text = [a[@"tier"] length] ? a[@"tier"] : @"";
    tier.font = TFTRoundedFont(13, UIFontWeightBold);
    tier.textColor = TFTTierColor(a[@"tier"] ?: @"");
    UILabel *desc = [UILabel new];
    desc.translatesAutoresizingMaskIntoConstraints = NO;
    desc.text = a[@"desc"] ?: @"";
    desc.font = TFTRoundedFont(12, UIFontWeightRegular);
    desc.textColor = [UIColor colorWithWhite:0.7 alpha:1];
    desc.numberOfLines = 3;
    for (UIView *v in @[iv, name, tier, desc]) [row addSubview:v];
    [NSLayoutConstraint activateConstraints:@[
        [iv.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:8],
        [iv.topAnchor constraintEqualToAnchor:row.topAnchor constant:10],
        [iv.widthAnchor constraintEqualToConstant:32], [iv.heightAnchor constraintEqualToConstant:32],
        [name.leadingAnchor constraintEqualToAnchor:iv.trailingAnchor constant:10],
        [name.topAnchor constraintEqualToAnchor:row.topAnchor constant:8],
        [name.trailingAnchor constraintLessThanOrEqualToAnchor:tier.leadingAnchor constant:-8],
        [tier.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-12],
        [tier.centerYAnchor constraintEqualToAnchor:name.centerYAnchor],
        [desc.leadingAnchor constraintEqualToAnchor:name.leadingAnchor],
        [desc.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-12],
        [desc.topAnchor constraintEqualToAnchor:name.bottomAnchor constant:2],
        [desc.bottomAnchor constraintEqualToAnchor:row.bottomAnchor constant:-8],
    ]];
    TFTAddPressAnimation(row);
    return row;
}

- (void)reloadCurrent {
    for (UIView *v in _current.arrangedSubviews) { [_current removeArrangedSubview:v]; [v removeFromSuperview]; }
    if (!_picked.count) {
        UILabel *l = [UILabel new];
        l.text = TFTL(@"Chưa chọn lõi (để trống thì AI dùng lõi của đội meta gần giống).", @"None (empty = AI uses the closest meta comp's augments).");
        l.numberOfLines = 0;
        l.font = TFTRoundedFont(13, UIFontWeightRegular);
        l.textColor = UIColor.secondaryLabelColor;
        [_current addArrangedSubview:l];
    }
    for (NSDictionary *a in _picked) {
        UIControl *r = [self rowFor:a picked:YES];
        r.accessibilityIdentifier = a[@"name"];
        [r addTarget:self action:@selector(removeTapped:) forControlEvents:UIControlEventTouchUpInside];
        [_current addArrangedSubview:r];
    }
}

- (void)reloadList {
    for (UIView *v in _list.arrangedSubviews) { [_list removeArrangedSubview:v]; [v removeFromSuperview]; }
    NSArray *rar = @[@"Prismatic", @"Gold", @"Silver"];
    NSString *want = rar[MAX(0, _seg.selectedSegmentIndex)];
    NSString *q = _search.text.lowercaseString ?: @"";
    NSMutableArray *rows = [NSMutableArray array];
    for (NSDictionary *a in [TFTMetaStore.shared allAugments]) {
        if (![[a[@"rarity"] lowercaseString] containsString:want.lowercaseString]) continue;
        if (q.length && ![[a[@"name"] lowercaseString] containsString:q]) continue;
        [rows addObject:a];
    }
    [rows sortUsingComparator:^NSComparisonResult(NSDictionary *x, NSDictionary *y) {
        NSInteger a = TierRank(x[@"tier"]), b = TierRank(y[@"tier"]);
        return a != b ? (a < b ? NSOrderedAscending : NSOrderedDescending) : [x[@"name"] localizedCompare:y[@"name"]];
    }];
    if (!rows.count) {
        UILabel *l = [UILabel new];
        l.text = TFTL(@"Đang tải danh sách lõi…", @"Loading augments…");
        l.font = TFTRoundedFont(13, UIFontWeightRegular);
        l.textColor = UIColor.secondaryLabelColor;
        [_list addArrangedSubview:l];
    }
    for (NSDictionary *a in rows) {
        UIControl *r = [self rowFor:a picked:NO];
        r.accessibilityIdentifier = a[@"name"];
        [r addTarget:self action:@selector(addTapped:) forControlEvents:UIControlEventTouchUpInside];
        [_list addArrangedSubview:r];
    }
}

- (void)addTapped:(UIControl *)r {
    if (_picked.count >= 3) { [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeWarning]; return; }
    for (NSDictionary *a in _picked) if ([a[@"name"] isEqualToString:r.accessibilityIdentifier]) return;
    for (NSDictionary *a in [TFTMetaStore.shared allAugments]) if ([a[@"name"] isEqualToString:r.accessibilityIdentifier]) { [_picked addObject:a]; break; }
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [self reloadCurrent];
}

- (void)removeTapped:(UIControl *)r {
    NSIndexSet *ix = [_picked indexesOfObjectsPassingTest:^BOOL(NSDictionary *a, NSUInteger i, BOOL *stop) { return [a[@"name"] isEqualToString:r.accessibilityIdentifier]; }];
    [_picked removeObjectsAtIndexes:ix];
    [self reloadCurrent];
}

- (void)done {
    if (self.onDone) self.onDone(_picked);
    [self.navigationController popViewControllerAnimated:YES];
}
@end

#pragma mark - Tự build đội hình (kéo thả)

@implementation TFTCompBuilderViewController {
    NSString *_compId;
    UITextField *_nameField;
    NSMutableArray<TFTMetaUnit *> *_team;
    NSMutableArray<NSDictionary *> *_augs;
    TFTBuilderBoardView *_board;
    UILabel *_teamTitle;
    UIButton *_augButton;
    UIScrollView *_savedRow, *_scroll;
    UIStackView *_savedStack;
    UISegmentedControl *_paletteSeg, *_costSeg, *_itemSeg;
    UITextField *_search;
    TFTWrapView *_palette;
    // kéo thả
    UIView *_dragView;
    NSString *_dragKind;      // "champ" | "item" | "unit"
    NSString *_dragKey;
    TFTMetaUnit *_dragUnit;
    NSMutableArray<NSDictionary *> *_history;   // thao tác thêm: @{t: u|i, u: unit, i: item}
    UIStackView *_augChips;
    NSMutableDictionary<NSNumber *, NSMutableArray<TFTMetaUnit *> *> *_boards;   // đội theo từng cấp
    NSInteger _level;
    UISegmentedControl *_levelSeg;
}

- (instancetype)initWithComp:(TFTMetaComp *)comp {
    if ((self = [super init])) {
        _compId = comp.compId.length && [comp.source isEqualToString:@"custom"] ? comp.compId : [@"custom:" stringByAppendingString:NSUUID.UUID.UUIDString];
        [self loadBoardsFrom:comp];
        _augs = [NSMutableArray array];
        for (NSUInteger i = 0; i < comp.augments.count; i++)
            [_augs addObject:@{@"name": comp.augments[i], @"key": i < comp.augmentKeys.count ? comp.augmentKeys[i] : @""}];
        _history = [NSMutableArray array];
        _nameField = [UITextField new];
        _nameField.text = comp.name.length ? comp.name : TFTL(@"Đội của tôi", @"My comp");
        self.title = TFTL(@"Tự build đội hình", @"Build your comp");
        [self fixPositions];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = BGColor();
    if (self.navigationController.viewControllers.firstObject == self && self.navigationController.presentingViewController)
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithImage:TFTBadgeIcon(@"xmark", UIColor.systemGrayColor, 28) style:UIBarButtonItemStylePlain target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:TFTBadgeIcon(@"plus", [UIColor colorWithRed:0.3 green:0.75 blue:0.45 alpha:1], 28) style:UIBarButtonItemStylePlain target:self action:@selector(newComp)];

    _scroll = [UIScrollView new];
    _scroll.translatesAutoresizingMaskIntoConstraints = NO;
    _scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    _scroll.delaysContentTouches = NO;
    [self.view addSubview:_scroll];
    UIStackView *st = [UIStackView new];
    st.axis = UILayoutConstraintAxisVertical;
    st.spacing = 12;
    st.translatesAutoresizingMaskIntoConstraints = NO;
    [_scroll addSubview:st];
    [NSLayoutConstraint activateConstraints:@[
        [_scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [_scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [_scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [st.topAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.topAnchor constant:12],
        [st.bottomAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.bottomAnchor constant:-30],
        [st.leadingAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.leadingAnchor constant:14],
        [st.trailingAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.trailingAnchor constant:-14],
    ]];

    // Đội đã lưu
    _savedRow = [UIScrollView new];
    _savedRow.showsHorizontalScrollIndicator = NO;
    [_savedRow.heightAnchor constraintEqualToConstant:40].active = YES;
    _savedStack = [UIStackView new];
    _savedStack.spacing = 8;
    _savedStack.translatesAutoresizingMaskIntoConstraints = NO;
    [_savedRow addSubview:_savedStack];
    [NSLayoutConstraint activateConstraints:@[
        [_savedStack.topAnchor constraintEqualToAnchor:_savedRow.contentLayoutGuide.topAnchor],
        [_savedStack.bottomAnchor constraintEqualToAnchor:_savedRow.contentLayoutGuide.bottomAnchor],
        [_savedStack.leadingAnchor constraintEqualToAnchor:_savedRow.contentLayoutGuide.leadingAnchor],
        [_savedStack.trailingAnchor constraintEqualToAnchor:_savedRow.contentLayoutGuide.trailingAnchor],
        [_savedStack.heightAnchor constraintEqualToAnchor:_savedRow.frameLayoutGuide.heightAnchor],
    ]];
    [st addArrangedSubview:_savedRow];

    _nameField.font = TFTRoundedFont(18, UIFontWeightBold);
    _nameField.textColor = UIColor.whiteColor;
    _nameField.backgroundColor = [UIColor colorWithWhite:1 alpha:0.06];
    _nameField.layer.cornerRadius = 12;
    _nameField.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 12, 10)];
    _nameField.leftViewMode = UITextFieldViewModeAlways;
    _nameField.placeholder = TFTL(@"Tên đội", @"Comp name");
    _nameField.returnKeyType = UIReturnKeyDone;
    [_nameField addTarget:_nameField action:@selector(resignFirstResponder) forControlEvents:UIControlEventEditingDidEndOnExit];
    [_nameField.heightAnchor constraintEqualToConstant:46].active = YES;
    [st addArrangedSubview:_nameField];

    _levelSeg = [[UISegmentedControl alloc] initWithItems:@[@"Lv4", @"Lv5", @"Lv6", @"Lv7", @"Lv8", @"Lv9", @"Lv10"]];
    _levelSeg.selectedSegmentIndex = _level - 4;
    [_levelSeg setTitleTextAttributes:@{NSFontAttributeName: TFTRoundedFont(14, UIFontWeightBold)} forState:UIControlStateNormal];
    [_levelSeg addTarget:self action:@selector(levelChanged) forControlEvents:UIControlEventValueChanged];
    [_levelSeg.heightAnchor constraintEqualToConstant:40].active = YES;
    [st addArrangedSubview:_levelSeg];
    _teamTitle = Section(@"");
    [st addArrangedSubview:_teamTitle];
    _board = [TFTBuilderBoardView new];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(boardTapped:)];
    [_board addGestureRecognizer:tap];
    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(boardDrag:)];
    lp.minimumPressDuration = 0.18;
    [_board addGestureRecognizer:lp];
    [st addArrangedSubview:_board];
    UILabel *hint = [UILabel new];
    hint.text = TFTL(@"Giữ rồi kéo tướng / trang bị thả vào ô · kéo tướng ra ngoài bàn để bỏ · chạm tướng để gỡ đồ hoặc xoá",
                     @"Hold and drag champions / items onto the board · drag a unit off the board to remove · tap a unit to remove items or the unit");
    hint.font = TFTRoundedFont(12, UIFontWeightRegular);
    hint.textColor = UIColor.secondaryLabelColor;
    hint.numberOfLines = 0;
    [st addArrangedSubview:hint];

    // Nút xoá nhanh
    UIButton *(^tool)(NSString *, NSString *, UIColor *, SEL) = ^UIButton *(NSString *title, NSString *sym, UIColor *col, SEL sel) {
        UIButtonConfiguration *c = [UIButtonConfiguration grayButtonConfiguration];
        c.title = title;
        c.image = TFTBadgeIcon(sym, col, 28);
        c.imagePlacement = NSDirectionalRectEdgeTop;
        c.imagePadding = 4;
        c.baseForegroundColor = col;
        c.cornerStyle = UIButtonConfigurationCornerStyleMedium;
        c.contentInsets = NSDirectionalEdgeInsetsMake(8, 2, 8, 2);
        c.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *in) {
            NSMutableDictionary *m = [in mutableCopy];
            m[NSFontAttributeName] = TFTRoundedFont(11, UIFontWeightSemibold);
            return m;
        };
        c.titleLineBreakMode = NSLineBreakByWordWrapping;
        UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:nil];
        b.titleLabel.numberOfLines = 2;
        b.titleLabel.textAlignment = NSTextAlignmentCenter;
        [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
        TFTAddPressAnimation(b);
        return b;
    };
    UIColor *amber = [UIColor colorWithRed:0.98 green:0.78 blue:0.36 alpha:1], *red = [UIColor colorWithRed:1.0 green:0.42 blue:0.42 alpha:1];
    UIStackView *tools = [[UIStackView alloc] initWithArrangedSubviews:@[
        tool(TFTL(@"Bỏ tướng\nvừa thêm", @"Undo\nunit"), @"arrow.uturn.backward", UIColor.whiteColor, @selector(undoUnit)),
        tool(TFTL(@"Bỏ đồ\nvừa lắp", @"Undo\nitem"), @"arrow.uturn.backward.circle", amber, @selector(undoItem)),
        tool(TFTL(@"Xoá hết\nđồ", @"Clear\nitems"), @"shield.slash", amber, @selector(clearItems)),
        tool(TFTL(@"Xoá hết\ntướng", @"Clear\nunits"), @"trash", red, @selector(clearAll)),
    ]];
    tools.distribution = UIStackViewDistributionFillEqually;
    tools.spacing = 6;
    [st addArrangedSubview:tools];

    // Lõi: chạm vào ô lõi để xoá
    UIStackView *augHead = [UIStackView new];
    augHead.spacing = 8;
    augHead.alignment = UIStackViewAlignmentCenter;
    UILabel *augTitle = Section(TFTL(@"Lõi", @"Augments"));
    [augHead addArrangedSubview:augTitle];
    UILabel *augHint = [UILabel new];
    augHint.text = TFTL(@"chạm vào lõi để xoá", @"tap to remove");
    augHint.font = TFTRoundedFont(12, UIFontWeightRegular);
    augHint.textColor = UIColor.secondaryLabelColor;
    [augHead addArrangedSubview:augHint];
    [augHead addArrangedSubview:[UIView new]];
    [st addArrangedSubview:augHead];
    _augChips = [UIStackView new];
    _augChips.axis = UILayoutConstraintAxisVertical;
    _augChips.spacing = 6;
    [st addArrangedSubview:_augChips];
    _augButton = Pill(TFTL(@"Thêm lõi", @"Add augment"), @"plus.circle.fill", [UIColor colorWithWhite:1 alpha:0.10], self, @selector(pickAugs));
    [st addArrangedSubview:_augButton];
    UIStackView *actions = [[UIStackView alloc] initWithArrangedSubviews:@[
        Pill(TFTL(@"Lưu", @"Save"), @"square.and.arrow.down.fill", [UIColor colorWithRed:0.25 green:0.45 blue:0.95 alpha:1], self, @selector(save)),
        Pill(TFTL(@"Theo đội này", @"Follow"), @"sparkle", [UIColor colorWithRed:0.55 green:0.35 blue:0.95 alpha:1], self, @selector(follow)),
    ]];
    actions.distribution = UIStackViewDistributionFillEqually;
    actions.spacing = 10;
    [st addArrangedSubview:actions];
    [st setCustomSpacing:20 afterView:actions];

    // Bảng chọn: Tướng / Trang bị
    _paletteSeg = [[UISegmentedControl alloc] initWithItems:@[TFTL(@"Tướng", @"Champions"), TFTL(@"Trang bị", @"Items")]];
    _paletteSeg.selectedSegmentIndex = 0;
    [_paletteSeg addTarget:self action:@selector(paletteModeChanged) forControlEvents:UIControlEventValueChanged];
    [_paletteSeg.heightAnchor constraintEqualToConstant:38].active = YES;
    [st addArrangedSubview:_paletteSeg];
    _search = [UITextField new];
    _search.placeholder = TFTL(@"Tìm…", @"Search…");
    _search.font = TFTRoundedFont(15, UIFontWeightRegular);
    _search.textColor = UIColor.whiteColor;
    _search.backgroundColor = [UIColor colorWithWhite:1 alpha:0.06];
    _search.layer.cornerRadius = 10;
    _search.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 10)];
    _search.leftViewMode = UITextFieldViewModeAlways;
    _search.clearButtonMode = UITextFieldViewModeWhileEditing;
    [_search addTarget:self action:@selector(reloadPalette) forControlEvents:UIControlEventEditingChanged];
    [_search.heightAnchor constraintEqualToConstant:38].active = YES;
    [st addArrangedSubview:_search];
    _costSeg = [[UISegmentedControl alloc] initWithItems:@[TFTL(@"Tất cả", @"All"), @"1", @"2", @"3", @"4", @"5", @"🔒"]];
    _costSeg.selectedSegmentIndex = 0;
    [_costSeg addTarget:self action:@selector(reloadPalette) forControlEvents:UIControlEventValueChanged];
    [st addArrangedSubview:_costSeg];
    _itemSeg = [[UISegmentedControl alloc] initWithItems:@[TFTL(@"Thường", @"Normal"), TFTL(@"Ánh Sáng", @"Radiant"), TFTL(@"Tạo Tác", @"Artifact"), TFTL(@"Ấn", @"Emblem")]];
    _itemSeg.selectedSegmentIndex = 0;
    _itemSeg.hidden = YES;
    [_itemSeg addTarget:self action:@selector(reloadPalette) forControlEvents:UIControlEventValueChanged];
    [st addArrangedSubview:_itemSeg];
    _palette = [TFTWrapView new];
    _palette.tileW = 56; _palette.tileH = 76; _palette.gap = 8;
    [st addArrangedSubview:_palette];

    [self refreshAugButton];
    [self reloadSaved];
    [self reloadTeam];
    [self reloadPalette];
    [TFTMetaStore.shared ensureLookup:^{ [self reloadPalette]; }];
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)newComp {
    _compId = [@"custom:" stringByAppendingString:NSUUID.UUID.UUIDString];
    _nameField.text = TFTL(@"Đội của tôi", @"My comp");
    [self loadBoardsFrom:nil];
    _levelSeg.selectedSegmentIndex = _level - 4;
    [_augs removeAllObjects];
    [_history removeAllObjects];
    [self refreshAugButton];
    [self reloadSaved];
    [self reloadTeam];
}

#pragma mark Lõi

- (void)refreshAugButton {
    for (UIView *v in _augChips.arrangedSubviews) { [_augChips removeArrangedSubview:v]; [v removeFromSuperview]; }
    for (NSDictionary *a in _augs) {
        UIButtonConfiguration *c = [UIButtonConfiguration filledButtonConfiguration];
        c.title = a[@"name"];
        c.image = TFTBadgeIcon(@"xmark", [UIColor colorWithRed:0.9 green:0.3 blue:0.35 alpha:1], 20);
        c.imagePlacement = NSDirectionalRectEdgeTrailing;
        c.imagePadding = 8;
        c.baseBackgroundColor = [UIColor colorWithRed:0.55 green:0.35 blue:0.95 alpha:0.35];
        c.baseForegroundColor = UIColor.whiteColor;
        c.cornerStyle = UIButtonConfigurationCornerStyleLarge;
        c.contentInsets = NSDirectionalEdgeInsetsMake(10, 14, 10, 14);
        c.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *in) {
            NSMutableDictionary *m = [in mutableCopy];
            m[NSFontAttributeName] = TFTRoundedFont(15, UIFontWeightSemibold);
            return m;
        };
        UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:nil];
        b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
        b.accessibilityIdentifier = a[@"name"];
        [b addTarget:self action:@selector(removeAug:) forControlEvents:UIControlEventTouchUpInside];
        TFTAddPressAnimation(b);
        [_augChips addArrangedSubview:b];
    }
    _augChips.hidden = _augs.count == 0;
    _augButton.hidden = _augs.count >= 3;
}

- (void)removeAug:(UIButton *)b {
    NSIndexSet *ix = [_augs indexesOfObjectsPassingTest:^BOOL(NSDictionary *a, NSUInteger i, BOOL *stop) { return [a[@"name"] isEqualToString:b.accessibilityIdentifier]; }];
    [_augs removeObjectsAtIndexes:ix];
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [self refreshAugButton];
}

#pragma mark Xoá nhanh

- (void)undoUnit {
    for (NSInteger i = (NSInteger)_history.count - 1; i >= 0; i--) {
        NSDictionary *h = _history[i];
        [_history removeObjectAtIndex:i];
        if ([h[@"t"] isEqualToString:@"u"] && [_team containsObject:h[@"u"]]) {
            [_team removeObject:h[@"u"]];
            [[UIImpactFeedbackGenerator new] impactOccurred];
            [self reloadTeam];
            return;
        }
    }
    if (_team.count) { [_team removeLastObject]; [self reloadTeam]; }
}

- (void)undoItem {
    for (NSInteger i = (NSInteger)_history.count - 1; i >= 0; i--) {
        NSDictionary *h = _history[i];
        if (![h[@"t"] isEqualToString:@"i"]) continue;
        [_history removeObjectAtIndex:i];
        TFTMetaUnit *u = h[@"u"];
        if (![_team containsObject:u]) continue;
        NSMutableArray *m = [u.items mutableCopy];
        NSUInteger idx = [m indexOfObjectIdenticalTo:h[@"i"]];
        if (idx == NSNotFound) continue;
        [m removeObjectAtIndex:idx];
        u.items = m;
        [[UIImpactFeedbackGenerator new] impactOccurred];
        [self reloadTeam];
        return;
    }
}

- (void)clearItems {
    for (TFTMetaUnit *u in _team) u.items = @[];
    [_history filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *h, NSDictionary *b) { return ![h[@"t"] isEqualToString:@"i"]; }]];
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    [self reloadTeam];
}

- (void)clearAll {
    if (!_team.count) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:TFTL(@"Xoá hết tướng?", @"Remove all units?")
                                                               message:TFTL(@"Bàn cờ sẽ trống (lõi và tên đội vẫn giữ).", @"The board will be empty (augments and name stay).")
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:TFTL(@"Huỷ", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:TFTL(@"Xoá hết", @"Remove all") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        [self->_team removeAllObjects];
        [self->_history removeAllObjects];
        [self reloadTeam];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)pickAugs {
    TFTAugmentPickerViewController *ap = [[TFTAugmentPickerViewController alloc] initWithPicked:_augs];
    __weak typeof(self) w = self;
    ap.onDone = ^(NSArray<NSDictionary *> *augs) {
        typeof(self) me = w;
        if (!me) return;
        me->_augs = [augs mutableCopy];
        [me refreshAugButton];
    };
    [self.navigationController pushViewController:ap animated:YES];
}

#pragma mark Đội đã lưu

- (void)reloadSaved {
    for (UIView *v in _savedStack.arrangedSubviews) { [_savedStack removeArrangedSubview:v]; [v removeFromSuperview]; }
    NSArray *saved = [TFTMetaStore.shared customComps];
    _savedRow.hidden = saved.count == 0;
    for (TFTMetaComp *c in saved) {
        UIButtonConfiguration *cfg = [UIButtonConfiguration grayButtonConfiguration];
        cfg.title = c.name;
        cfg.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
        cfg.baseForegroundColor = [c.compId isEqualToString:_compId] ? [UIColor colorWithRed:0.98 green:0.82 blue:0.36 alpha:1] : UIColor.whiteColor;
        UIButton *b = [UIButton buttonWithConfiguration:cfg primaryAction:nil];
        __weak typeof(self) w = self;
        NSString *cid = c.compId;
        b.menu = [UIMenu menuWithChildren:@[
            [UIAction actionWithTitle:TFTL(@"Theo đội này", @"Follow") image:TFTBadgeIcon(@"sparkle", UIColor.systemPurpleColor, 24) identifier:nil handler:^(UIAction *a) {
                TFTMetaComp *x = [TFTMetaStore.shared compWithId:cid];
                if (x) [w followComp:x];
            }],
            [UIAction actionWithTitle:TFTL(@"Sửa", @"Edit") image:TFTBadgeIcon(@"pencil", UIColor.systemBlueColor, 24) identifier:nil handler:^(UIAction *a) {
                TFTMetaComp *x = [TFTMetaStore.shared compWithId:cid];
                if (x) [w loadComp:x];
            }],
            [UIAction actionWithTitle:TFTL(@"Xoá", @"Delete") image:TFTBadgeIcon(@"trash", UIColor.systemRedColor, 24) identifier:nil
                              handler:^(UIAction *a) { [TFTMetaStore.shared deleteCustomComp:cid]; [w reloadSaved]; }],
        ]];
        b.showsMenuAsPrimaryAction = YES;
        [_savedStack addArrangedSubview:b];
    }
}

- (void)loadComp:(TFTMetaComp *)c {
    _compId = c.compId;
    _nameField.text = c.name;
    [self loadBoardsFrom:c];
    _levelSeg.selectedSegmentIndex = _level - 4;
    [_augs removeAllObjects];
    for (NSUInteger i = 0; i < c.augments.count; i++)
        [_augs addObject:@{@"name": c.augments[i], @"key": i < c.augmentKeys.count ? c.augmentKeys[i] : @""}];
    [_history removeAllObjects];
    [self fixPositions];
    [self refreshAugButton];
    [self reloadSaved];
    [self reloadTeam];
}

#pragma mark Theo cấp

static NSMutableArray<TFTMetaUnit *> *CopyUnits(NSArray<TFTMetaUnit *> *src) {
    NSMutableArray *out = [NSMutableArray array];
    for (TFTMetaUnit *u in src) [out addObject:[TFTMetaUnit unitFromDictionary:[u dictionary]]];
    return out;
}

- (void)loadBoardsFrom:(TFTMetaComp *)comp {
    _boards = [NSMutableDictionary dictionary];
    for (NSInteger L = 4; L <= 10; L++) _boards[@(L)] = [NSMutableArray array];
    if (comp.levelBoards.count) {
        for (NSNumber *L in comp.levelBoards) if (L.integerValue >= 4 && L.integerValue <= 10) _boards[L] = CopyUnits(comp.levelBoards[L]);
    } else if (comp.units.count) {
        NSInteger L = MIN(10, MAX(4, (NSInteger)comp.units.count));
        _boards[@(L)] = CopyUnits(comp.units);
    }
    _level = 8;
    for (NSInteger L = 10; L >= 4; L--) if (_boards[@(L)].count) { _level = L; break; }
    _team = _boards[@(_level)];
    [_history removeAllObjects];
    [self fixPositions];
}

- (void)levelChanged {
    NSInteger L = _levelSeg.selectedSegmentIndex + 4;
    if (L == _level) return;
    NSMutableArray *dest = _boards[@(L)];
    if (!dest.count) {
        // Cấp còn trống: chép đội của cấp gần nhất bên dưới (bỏ bớt nếu vượt số ô của cấp).
        for (NSInteger p = L - 1; p >= 4; p--) if (_boards[@(p)].count) { dest = CopyUnits(_boards[@(p)]); break; }
        if (!dest.count) for (NSInteger p = L + 1; p <= 10; p++) if (_boards[@(p)].count) { dest = CopyUnits(_boards[@(p)]); break; }
        while (dest.count > (NSUInteger)L) [dest removeLastObject];
        _boards[@(L)] = dest ?: [NSMutableArray array];
    }
    _level = L;
    _team = _boards[@(L)];
    [_history removeAllObjects];
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [self fixPositions];
    [self reloadTeam];
}

#pragma mark Đội trên bàn

// Tướng chưa có ô (đội cũ) → đặt vào ô trống theo vai trò.
- (void)fixPositions {
    NSMutableSet *used = [NSMutableSet set];
    for (TFTMetaUnit *u in _team) if (u.pos >= 0 && u.pos <= 27 && ![used containsObject:@(u.pos)]) [used addObject:@(u.pos)]; else u.pos = -1;
    for (TFTMetaUnit *u in _team) {
        if (u.pos >= 0) continue;
        BOOL front = [u.role isEqualToString:@"tank"] || [u.role isEqualToString:@"fighter"];
        NSArray *order = front ? @[@3, @2, @4, @1, @5, @0, @6, @10, @9, @11] : @[@24, @23, @25, @22, @26, @21, @27, @17, @16, @18];
        for (NSNumber *n in order) if (![used containsObject:n]) { u.pos = n.integerValue; [used addObject:n]; break; }
        if (u.pos < 0) for (NSInteger i = 0; i < 28; i++) if (![used containsObject:@(i)]) { u.pos = i; [used addObject:@(i)]; break; }
    }
}

- (void)reloadTeam {
    _board.units = _team;
    NSInteger cost = 0;
    for (TFTMetaUnit *u in _team) cost += u.cost;
    _teamTitle.text = [NSString stringWithFormat:TFTL(@"Đội Lv%ld · %lu/%ld tướng · %ld vàng", @"Lv%ld board · %lu/%ld · %ld gold"), (long)_level, (unsigned long)_team.count, (long)_level, (long)cost];
    if (_paletteSeg.selectedSegmentIndex == 0) [self reloadPalette];
}

- (NSInteger)firstFreeCellFor:(NSString *)role {
    BOOL front = [role isEqualToString:@"tank"] || [role isEqualToString:@"fighter"];
    NSArray *order = front ? @[@3, @2, @4, @1, @5, @0, @6, @10, @9, @11, @8, @12] : @[@24, @23, @25, @22, @26, @21, @27, @17, @16, @18, @15, @19];
    for (NSNumber *n in order) if (![_board unitAtCell:n.integerValue]) return n.integerValue;
    for (NSInteger i = 0; i < 28; i++) if (![_board unitAtCell:i]) return i;
    return -1;
}

- (TFTMetaUnit *)makeUnit:(NSString *)key {
    for (NSDictionary *c in [TFTMetaStore.shared allChampions]) {
        if (![c[@"key"] isEqualToString:key]) continue;
        TFTMetaUnit *u = [TFTMetaUnit new];
        u.key = c[@"key"]; u.name = c[@"name"]; u.cost = [c[@"cost"] integerValue];
        u.star = 2; u.role = c[@"role"] ?: @""; u.unlock = c[@"unlock"] ?: @""; u.items = @[];
        u.imageURL = [c[@"image"] length] ? c[@"image"] : [NSString stringWithFormat:@"https://cdn.metatft.com/file/metatft/champions/%@.png", u.key.lowercaseString];
        return u;
    }
    return nil;
}

- (TFTMetaUnit *)teamUnit:(NSString *)key { for (TFTMetaUnit *u in _team) if ([u.key isEqualToString:key]) return u; return nil; }

- (TFTMetaItem *)itemForKey:(NSString *)key {
    NSDictionary *cat = [TFTMetaStore.shared itemCatalog];
    NSString *bare = [key hasPrefix:@"DA_"] ? [key substringFromIndex:3] : key;
    for (NSString *k in cat) for (TFTMetaItem *it in cat[k]) {
        NSString *ik = [it.key hasPrefix:@"DA_"] ? [it.key substringFromIndex:3] : it.key;
        if ([it.key isEqualToString:key] || [ik caseInsensitiveCompare:bare] == NSOrderedSame) return it;
    }
    return nil;
}

// Đặt tướng (mới hoặc đang có) vào ô; ô có người thì đổi chỗ.
- (void)placeChamp:(NSString *)key atCell:(NSInteger)cell {
    TFTMetaUnit *u = [self teamUnit:key];
    if (!u) {
        if (_team.count >= (NSUInteger)_level) {   // mỗi cấp chỉ ra sân được số tướng bằng cấp
            [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeWarning];
            return;
        }
        u = [self makeUnit:key];
        if (!u) return;
        u.pos = -1;
        [_team addObject:u];
        [_history addObject:@{@"t": @"u", @"u": u}];
    }
    if (cell < 0) cell = [self firstFreeCellFor:u.role];
    TFTMetaUnit *occ = [_board unitAtCell:cell];
    if (occ && occ != u) occ.pos = u.pos >= 0 ? u.pos : [self firstFreeCellFor:occ.role];
    u.pos = cell;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [self reloadTeam];
}

- (void)giveItem:(NSString *)key toCell:(NSInteger)cell {
    TFTMetaUnit *u = [_board unitAtCell:cell];
    TFTMetaItem *it = [self itemForKey:key];
    if (!u || !it) return;
    if (u.items.count >= 3) { [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeWarning]; return; }
    u.items = [(u.items ?: @[]) arrayByAddingObject:it];
    [_history addObject:@{@"t": @"i", @"u": u, @"i": it}];
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [self reloadTeam];
}

- (void)boardTapped:(UITapGestureRecognizer *)g {
    NSInteger cell = [_board cellAtPoint:[g locationInView:_board]];
    TFTMetaUnit *u = cell >= 0 ? [_board unitAtCell:cell] : nil;
    if (!u) return;
    NSMutableString *msg = [NSMutableString string];
    if (u.unlock.length) [msg appendFormat:TFTL(@"🔓 Cách mở khoá: %@\n\n", @"🔓 How to unlock: %@\n\n"), u.unlock];
    if (u.items.count) {
        for (TFTMetaItem *it in u.items) [msg appendFormat:@"• %@%@\n", it.name, it.desc.length ? [@": " stringByAppendingString:it.desc] : @""];
        [msg appendString:@"\n"];
    }
    [msg appendString:TFTL(@"Kéo trang bị từ bảng bên dưới thả lên tướng để lắp đồ.", @"Drag items from below onto the unit to equip.")];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:u.name message:msg preferredStyle:UIAlertControllerStyleActionSheet];
    NSMutableArray<TFTMetaItem *> *rec = [NSMutableArray array];
    for (NSString *k in [TFTMetaStore.shared recommendedItemKeysForChampionName:u.name]) {
        TFTMetaItem *it = [self itemForKey:k];
        if (it && rec.count < 3) [rec addObject:it];
    }
    if (rec.count) {
        NSMutableArray *names = [NSMutableArray array];
        for (TFTMetaItem *it in rec) [names addObject:it.name];
        [ac addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:TFTL(@"Lắp đồ gợi ý: %@", @"Equip suggested: %@"), [names componentsJoinedByString:@", "]]
                                               style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { u.items = rec; [self reloadTeam]; }]];
    }
    for (TFTMetaItem *it in u.items) {
        [ac addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:TFTL(@"Gỡ %@", @"Remove %@"), it.name] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            NSMutableArray *m = [u.items mutableCopy];
            [m removeObject:it];
            u.items = m;
            [self reloadTeam];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:TFTL(@"Bỏ tướng khỏi đội", @"Remove from team") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [self->_team removeObject:u];
        [self reloadTeam];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:TFTL(@"Đóng", @"Close") style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView = _board;
    ac.popoverPresentationController.sourceRect = (CGRect){[_board centerOfCell:cell], CGSizeMake(1, 1)};
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark Kéo thả

- (void)beginDragWithImage:(NSString *)url kind:(NSString *)kind key:(NSString *)key unit:(TFTMetaUnit *)unit at:(CGPoint)p {
    _dragKind = kind; _dragKey = key; _dragUnit = unit;
    CGFloat side = [kind isEqualToString:@"item"] ? 44 : 58;
    _dragView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, side, side)];
    _dragView.userInteractionEnabled = NO;
    UIImageView *iv = [[UIImageView alloc] initWithFrame:_dragView.bounds];
    iv.contentMode = UIViewContentModeScaleAspectFill;
    iv.layer.cornerRadius = side / 4;
    iv.clipsToBounds = YES;
    iv.layer.borderWidth = 2;
    iv.layer.borderColor = [UIColor colorWithRed:0.98 green:0.82 blue:0.36 alpha:1].CGColor;
    [TFTImageLoader loadURL:url into:iv];
    [_dragView addSubview:iv];
    _dragView.layer.shadowColor = UIColor.blackColor.CGColor;
    _dragView.layer.shadowOpacity = 0.5;
    _dragView.layer.shadowRadius = 8;
    _dragView.center = CGPointMake(p.x, p.y - side * 0.6);
    _dragView.transform = CGAffineTransformMakeScale(0.6, 0.6);
    [self.view addSubview:_dragView];
    [UIView animateWithDuration:0.15 animations:^{ self->_dragView.transform = CGAffineTransformMakeScale(1.1, 1.1); }];
    _scroll.scrollEnabled = NO;
    [[UIImpactFeedbackGenerator new] impactOccurred];
}

- (void)moveDragTo:(CGPoint)p {
    _dragView.center = CGPointMake(p.x, p.y - _dragView.bounds.size.height * 0.6);
    CGPoint bp = [self.view convertPoint:_dragView.center toView:_board];
    _board.highlightCell = [_board cellAtPoint:bp];
}

- (void)endDragAt:(CGPoint)p cancelled:(BOOL)cancelled {
    _scroll.scrollEnabled = YES;
    CGPoint bp = [self.view convertPoint:_dragView.center toView:_board];
    NSInteger cell = cancelled ? -1 : [_board cellAtPoint:bp];
    _board.highlightCell = -1;
    UIView *dv = _dragView;
    _dragView = nil;
    [UIView animateWithDuration:0.15 animations:^{ dv.alpha = 0; dv.transform = CGAffineTransformMakeScale(0.5, 0.5); } completion:^(BOOL f) { [dv removeFromSuperview]; }];
    if (cancelled) return;
    if ([_dragKind isEqualToString:@"champ"]) { if (cell >= 0) [self placeChamp:_dragKey atCell:cell]; }
    else if ([_dragKind isEqualToString:@"item"]) { if (cell >= 0) [self giveItem:_dragKey toCell:cell]; }
    else if ([_dragKind isEqualToString:@"unit"] && _dragUnit) {
        if (cell >= 0) [self placeChamp:_dragUnit.key atCell:cell];
        else { [_team removeObject:_dragUnit]; [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess]; [self reloadTeam]; }   // thả ra ngoài bàn = bỏ
    }
    _dragUnit = nil;
}

- (void)boardDrag:(UILongPressGestureRecognizer *)g {
    CGPoint p = [g locationInView:self.view];
    if (g.state == UIGestureRecognizerStateBegan) {
        NSInteger cell = [_board cellAtPoint:[g locationInView:_board]];
        TFTMetaUnit *u = cell >= 0 ? [_board unitAtCell:cell] : nil;
        if (!u) { g.enabled = NO; g.enabled = YES; return; }
        [self beginDragWithImage:u.imageURL kind:@"unit" key:u.key unit:u at:p];
    } else if (!_dragView) {
        return;
    } else if (g.state == UIGestureRecognizerStateChanged) {
        [self moveDragTo:p];
    } else {
        [self endDragAt:p cancelled:g.state == UIGestureRecognizerStateCancelled];
    }
}

- (void)paletteDrag:(UILongPressGestureRecognizer *)g {
    TFTPickTile *t = (TFTPickTile *)g.view;
    CGPoint p = [g locationInView:self.view];
    BOOL items = _paletteSeg.selectedSegmentIndex == 1;
    if (g.state == UIGestureRecognizerStateBegan) {
        NSString *url = items ? [self itemForKey:t.key].imageURL : [self makeUnit:t.key].imageURL;
        [self beginDragWithImage:url kind:items ? @"item" : @"champ" key:t.key unit:nil at:p];
    } else if (!_dragView) {
        return;
    } else if (g.state == UIGestureRecognizerStateChanged) {
        [self moveDragTo:p];
    } else {
        [self endDragAt:p cancelled:g.state == UIGestureRecognizerStateCancelled];
    }
}

// Chạm nhanh vào tướng ở bảng chọn: thêm vào ô trống (hoặc bỏ nếu đã có).
- (void)paletteTapped:(TFTPickTile *)t {
    if (_paletteSeg.selectedSegmentIndex == 1) {
        TFTMetaItem *it = [self itemForKey:t.key];
        NSMutableString *msg = [NSMutableString string];
        if (it.components.count >= 2) [msg appendFormat:TFTL(@"Ghép từ: %@ + %@\n\n", @"Built from: %@ + %@\n\n"), it.components[0].name, it.components[1].name];
        if (it.desc.length) [msg appendFormat:@"%@\n\n", it.desc];
        [msg appendString:TFTL(@"Giữ và kéo món này thả lên tướng trên bàn cờ để lắp.", @"Hold and drag this item onto a unit on the board.")];
        UIAlertController *a = [UIAlertController alertControllerWithTitle:it.name ?: @"" message:msg preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    TFTMetaUnit *have = [self teamUnit:t.key];
    if (have) { [_team removeObject:have]; [[UISelectionFeedbackGenerator new] selectionChanged]; [self reloadTeam]; return; }
    [self placeChamp:t.key atCell:-1];
}

#pragma mark Bảng chọn

- (void)paletteModeChanged {
    BOOL items = _paletteSeg.selectedSegmentIndex == 1;
    _costSeg.hidden = items;
    _itemSeg.hidden = !items;
    _search.text = @"";
    _palette.tileW = items ? 52 : 56;
    _palette.tileH = items ? 72 : 76;
    [self reloadPalette];
}

- (void)reloadPalette {
    for (UIView *v in _palette.subviews) [v removeFromSuperview];
    NSString *q = _search.text.lowercaseString ?: @"";
    BOOL items = _paletteSeg.selectedSegmentIndex == 1;
    NSUInteger shown = 0;
    if (items) {
        NSArray *keys = @[@"normal", @"radiant", @"artifact", @"emblem"];
        for (TFTMetaItem *it in [TFTMetaStore.shared itemCatalog][keys[MAX(0, _itemSeg.selectedSegmentIndex)]]) {
            if (q.length && ![it.name.lowercaseString containsString:q]) continue;
            TFTPickTile *t = [[TFTPickTile alloc] initWithURL:it.imageURL title:it.name border:[UIColor colorWithWhite:1 alpha:0.15] side:52];
            t.key = it.key;
            [self wireTile:t];
            [_palette addSubview:t];
            shown++;
        }
    } else {
        NSInteger cost = _costSeg.selectedSegmentIndex;   // 6 = tướng mở khoá / đặc biệt
        NSMutableDictionary *nameCount = [NSMutableDictionary dictionary];
        for (NSDictionary *c in [TFTMetaStore.shared allChampions]) nameCount[c[@"name"]] = @([nameCount[c[@"name"]] integerValue] + 1);
        NSArray *sorted = [[TFTMetaStore.shared allChampions] sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            NSComparisonResult r = [a[@"cost"] compare:b[@"cost"]];
            return r != NSOrderedSame ? r : [a[@"name"] localizedCompare:b[@"name"]];
        }];
        for (NSDictionary *c in sorted) {
            BOOL locked = [c[@"unlock"] length] > 0 || [c[@"cost"] integerValue] > 5;
            if (cost == 6) { if (!locked) continue; }
            else if (cost > 0 && [c[@"cost"] integerValue] != cost) continue;
            if (q.length && ![[c[@"name"] lowercaseString] containsString:q]) continue;
            NSString *url = [c[@"image"] length] ? c[@"image"] : [NSString stringWithFormat:@"https://cdn.metatft.com/file/metatft/champions/%@.png", [c[@"key"] lowercaseString]];
            NSString *title = c[@"name"];
            if ([nameCount[title] integerValue] > 1 && [c[@"trait"] length]) title = [NSString stringWithFormat:@"%@ (%@)", title, c[@"trait"]];
            TFTPickTile *t = [[TFTPickTile alloc] initWithURL:url title:title border:TFTCostColor([c[@"cost"] integerValue]) side:56];
            t.key = c[@"key"];
            t.picked = [self teamUnit:c[@"key"]] != nil;
            [t setLocked:locked];
            [self wireTile:t];
            [_palette addSubview:t];
            shown++;
        }
    }
    if (!shown) {
        UILabel *l = [UILabel new];
        l.text = TFTL(@"Đang tải dữ liệu… (cần mạng lần đầu)", @"Loading data… (needs internet the first time)");
        l.font = TFTRoundedFont(13, UIFontWeightRegular);
        l.textColor = UIColor.secondaryLabelColor;
        l.numberOfLines = 0;
        [_palette addSubview:l];
    }
    [_palette setNeedsLayout];
    [_palette invalidateIntrinsicContentSize];
}

- (void)wireTile:(TFTPickTile *)t {
    [t addTarget:self action:@selector(paletteTapped:) forControlEvents:UIControlEventTouchUpInside];
    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(paletteDrag:)];
    lp.minimumPressDuration = 0.25;
    lp.cancelsTouchesInView = YES;
    [t addGestureRecognizer:lp];
}

#pragma mark Lưu / theo

- (TFTMetaComp *)buildComp {
    TFTMetaComp *c = [TFTMetaComp new];
    c.compId = _compId;
    c.source = @"custom";
    NSString *name = [_nameField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    c.name = name.length ? name : TFTL(@"Đội của tôi", @"My comp");
    c.tier = @""; c.levelling = @""; c.tag = TFTL(@"Tự build", @"Custom");
    NSMutableDictionary *lb = [NSMutableDictionary dictionary];
    NSArray *final = @[];
    for (NSInteger L = 4; L <= 10; L++) if (_boards[@(L)].count) { lb[@(L)] = [_boards[@(L)] copy]; final = lb[@(L)]; }
    NSInteger cost = 0;
    for (TFTMetaUnit *u in final) cost += u.cost;
    c.cost = cost;
    c.units = final;                       // đội cuối = cấp cao nhất đã build
    c.levelBoards = lb.count ? lb : nil;
    NSMutableArray *an = [NSMutableArray array], *ak = [NSMutableArray array];
    for (NSDictionary *a in _augs) { [an addObject:a[@"name"] ?: @""]; [ak addObject:a[@"key"] ?: @""]; }
    c.augments = an; c.augmentKeys = ak; c.traits = @[];
    return c;
}

- (BOOL)save {
    NSUInteger maxUnits = 0;
    for (NSNumber *L in _boards) maxUnits = MAX(maxUnits, _boards[L].count);
    if (maxUnits < 3) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:TFTL(@"Chưa đủ tướng", @"Not enough units")
                                                                   message:TFTL(@"Đặt ít nhất 3 tướng lên bàn cờ.", @"Place at least 3 champions on the board.")
                                                            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return NO;
    }
    [TFTMetaStore.shared saveCustomComp:[self buildComp]];
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    [self reloadSaved];
    return YES;
}

- (void)follow { if ([self save]) [self followComp:[self buildComp]]; }

- (void)followComp:(TFTMetaComp *)c {
    [NSNotificationCenter.defaultCenter postNotificationName:TFTFollowCompNotification object:c];
    if (self.presentingViewController) [self dismissViewControllerAnimated:YES completion:nil];
    else if (self.tabBarController) self.tabBarController.selectedIndex = 1;   // sang tab HD & AI để xem hướng dẫn
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadSaved];
    [TFTMetaStore.shared ensureLookup:^{ [self reloadPalette]; }];
}
@end
