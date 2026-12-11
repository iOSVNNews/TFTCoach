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
    c.image = [UIImage systemImageNamed:symbol];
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

#pragma mark - Chọn trang bị

@interface TFTItemPickerViewController : UIViewController
@property (nonatomic, copy) void (^onDone)(NSArray<TFTMetaItem *> *items);
- (instancetype)initWithUnit:(TFTMetaUnit *)unit;
@end

@implementation TFTItemPickerViewController {
    TFTMetaUnit *_unit;
    NSMutableArray<TFTMetaItem *> *_picked;
    UISegmentedControl *_seg;
    TFTWrapView *_grid, *_current;
    NSDictionary<NSString *, NSArray<TFTMetaItem *> *> *_catalog;
}

- (instancetype)initWithUnit:(TFTMetaUnit *)unit {
    if ((self = [super init])) {
        _unit = unit;
        _picked = [unit.items mutableCopy] ?: [NSMutableArray array];
        _catalog = [TFTMetaStore.shared itemCatalog];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = BGColor();
    self.title = [NSString stringWithFormat:TFTL(@"Trang bị · %@", @"Items · %@"), _unit.name];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:TFTL(@"Xong", @"Done") style:UIBarButtonItemStyleDone target:self action:@selector(done)];
    UIScrollView *sv = [UIScrollView new];
    sv.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:sv];
    UIStackView *st = [UIStackView new];
    st.axis = UILayoutConstraintAxisVertical;
    st.spacing = 12;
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
    [st addArrangedSubview:Section(TFTL(@"Đang lắp (tối đa 3)", @"Equipped (max 3)"))];
    _current = [TFTWrapView new];
    _current.tileW = 58; _current.tileH = 78; _current.gap = 8;
    [st addArrangedSubview:_current];
    _seg = [[UISegmentedControl alloc] initWithItems:@[TFTL(@"Thường", @"Normal"), TFTL(@"Ánh Sáng", @"Radiant"), TFTL(@"Tạo Tác", @"Artifact"), TFTL(@"Ấn", @"Emblem")]];
    _seg.selectedSegmentIndex = 0;
    [_seg addTarget:self action:@selector(reloadGrid) forControlEvents:UIControlEventValueChanged];
    [st addArrangedSubview:_seg];
    _grid = [TFTWrapView new];
    _grid.tileW = 58; _grid.tileH = 78; _grid.gap = 8;
    [st addArrangedSubview:_grid];
    [self reloadCurrent];
    [self reloadGrid];
    [TFTMetaStore.shared ensureLookup:^{
        self->_catalog = [TFTMetaStore.shared itemCatalog];
        [self reloadGrid];
    }];
}

- (NSArray<TFTMetaItem *> *)currentList {
    NSArray *keys = @[@"normal", @"radiant", @"artifact", @"emblem"];
    return _catalog[keys[MAX(0, _seg.selectedSegmentIndex)]] ?: @[];
}

- (void)reloadCurrent {
    for (UIView *v in _current.subviews) [v removeFromSuperview];
    if (!_picked.count) {
        UILabel *l = [UILabel new];
        l.text = TFTL(@"Chưa lắp đồ", @"No items");
        l.font = TFTRoundedFont(13, UIFontWeightRegular);
        l.textColor = UIColor.secondaryLabelColor;
        [_current addSubview:l];
    }
    for (TFTMetaItem *it in _picked) {
        TFTPickTile *t = [[TFTPickTile alloc] initWithURL:it.imageURL title:it.name border:[UIColor colorWithRed:0.98 green:0.82 blue:0.36 alpha:1] side:58];
        t.key = it.key;
        [t addTarget:self action:@selector(removeTapped:) forControlEvents:UIControlEventTouchUpInside];
        [_current addSubview:t];
    }
    [_current setNeedsLayout];
    [_current invalidateIntrinsicContentSize];
}

- (void)reloadGrid {
    for (UIView *v in _grid.subviews) [v removeFromSuperview];
    NSArray *list = [self currentList];
    if (!list.count) {
        UILabel *l = [UILabel new];
        l.text = TFTL(@"Đang tải danh sách trang bị…", @"Loading items…");
        l.numberOfLines = 0;
        l.font = TFTRoundedFont(13, UIFontWeightRegular);
        l.textColor = UIColor.secondaryLabelColor;
        [_grid addSubview:l];
    }
    for (TFTMetaItem *it in list) {
        TFTPickTile *t = [[TFTPickTile alloc] initWithURL:it.imageURL title:it.name border:[UIColor colorWithWhite:1 alpha:0.12] side:58];
        t.key = it.key;
        [t addTarget:self action:@selector(itemTapped:) forControlEvents:UIControlEventTouchUpInside];
        [_grid addSubview:t];
    }
    [_grid setNeedsLayout];
    [_grid invalidateIntrinsicContentSize];
}

- (void)itemTapped:(TFTPickTile *)t {
    if (_picked.count >= 3) { [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeWarning]; return; }
    for (TFTMetaItem *it in [self currentList]) if ([it.key isEqualToString:t.key]) { [_picked addObject:it]; break; }
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [self reloadCurrent];
}

- (void)removeTapped:(TFTPickTile *)t {
    for (NSUInteger i = 0; i < _picked.count; i++) if ([_picked[i].key isEqualToString:t.key]) { [_picked removeObjectAtIndex:i]; break; }
    [self reloadCurrent];
}

- (void)done {
    if (self.onDone) self.onDone(_picked);
    [self.navigationController popViewControllerAnimated:YES];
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
    [row.heightAnchor constraintEqualToConstant:46].active = YES;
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
    for (UIView *v in @[iv, name, tier]) [row addSubview:v];
    [NSLayoutConstraint activateConstraints:@[
        [iv.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:8],
        [iv.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [iv.widthAnchor constraintEqualToConstant:32], [iv.heightAnchor constraintEqualToConstant:32],
        [name.leadingAnchor constraintEqualToAnchor:iv.trailingAnchor constant:10],
        [name.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [name.trailingAnchor constraintLessThanOrEqualToAnchor:tier.leadingAnchor constant:-8],
        [tier.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-12],
        [tier.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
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

#pragma mark - Tự build đội hình

@implementation TFTCompBuilderViewController {
    NSString *_compId;
    UITextField *_nameField;
    NSMutableArray<TFTMetaUnit *> *_team;
    TFTHexBoardView *_board;
    TFTWrapView *_teamGrid, *_champGrid;
    UISegmentedControl *_costSeg;
    UITextField *_search;
    UILabel *_teamTitle;
    UIScrollView *_savedRow;
    UIStackView *_savedStack;
    NSMutableArray<NSDictionary *> *_augs;   // @{name, key}
    UIButton *_augButton;
}

- (instancetype)initWithComp:(TFTMetaComp *)comp {
    if ((self = [super init])) {
        _compId = comp.compId.length && [comp.source isEqualToString:@"custom"] ? comp.compId : [@"custom:" stringByAppendingString:NSUUID.UUID.UUIDString];
        _team = [NSMutableArray array];
        for (TFTMetaUnit *u in comp.units) [_team addObject:[TFTMetaUnit unitFromDictionary:[u dictionary]]];
        _augs = [NSMutableArray array];
        for (NSUInteger i = 0; i < comp.augments.count; i++)
            [_augs addObject:@{@"name": comp.augments[i], @"key": i < comp.augmentKeys.count ? comp.augmentKeys[i] : @""}];
        self.title = TFTL(@"Tự build đội hình", @"Build your comp");
        _nameField = [UITextField new];
        _nameField.text = comp.name.length ? comp.name : TFTL(@"Đội của tôi", @"My comp");
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = BGColor();
    if (self.navigationController.viewControllers.firstObject == self)
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"plus.square.on.square"] style:UIBarButtonItemStylePlain target:self action:@selector(newComp)];

    UIScrollView *sv = [UIScrollView new];
    sv.translatesAutoresizingMaskIntoConstraints = NO;
    sv.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [self.view addSubview:sv];
    UIStackView *st = [UIStackView new];
    st.axis = UILayoutConstraintAxisVertical;
    st.spacing = 12;
    st.translatesAutoresizingMaskIntoConstraints = NO;
    [sv addSubview:st];
    [NSLayoutConstraint activateConstraints:@[
        [sv.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [sv.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [sv.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [sv.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [st.topAnchor constraintEqualToAnchor:sv.contentLayoutGuide.topAnchor constant:12],
        [st.bottomAnchor constraintEqualToAnchor:sv.contentLayoutGuide.bottomAnchor constant:-30],
        [st.leadingAnchor constraintEqualToAnchor:sv.frameLayoutGuide.leadingAnchor constant:16],
        [st.trailingAnchor constraintEqualToAnchor:sv.frameLayoutGuide.trailingAnchor constant:-16],
    ]];

    // Đội đã lưu
    [st addArrangedSubview:Section(TFTL(@"Đội đã lưu", @"Saved comps"))];
    _savedRow = [UIScrollView new];
    _savedRow.showsHorizontalScrollIndicator = NO;
    [_savedRow.heightAnchor constraintEqualToConstant:44].active = YES;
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

    // Tên đội
    _nameField.font = TFTRoundedFont(18, UIFontWeightBold);
    _nameField.textColor = UIColor.whiteColor;
    _nameField.backgroundColor = [UIColor colorWithWhite:1 alpha:0.06];
    _nameField.layer.cornerRadius = 12;
    _nameField.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 12, 10)];
    _nameField.leftViewMode = UITextFieldViewModeAlways;
    _nameField.placeholder = TFTL(@"Tên đội", @"Comp name");
    _nameField.returnKeyType = UIReturnKeyDone;
    [_nameField addTarget:_nameField action:@selector(resignFirstResponder) forControlEvents:UIControlEventEditingDidEndOnExit];
    [_nameField.heightAnchor constraintEqualToConstant:48].active = YES;
    [st addArrangedSubview:_nameField];

    // Bàn cờ + đội
    _board = [TFTHexBoardView new];
    _board.backgroundColor = [UIColor colorWithWhite:1 alpha:0.03];
    _board.layer.cornerRadius = 12;
    [_board.heightAnchor constraintEqualToAnchor:_board.widthAnchor multiplier:0.62].active = YES;
    [st addArrangedSubview:_board];
    _teamTitle = Section(@"");
    [st addArrangedSubview:_teamTitle];
    UILabel *hint = [UILabel new];
    hint.text = TFTL(@"Chạm tướng trong đội để ghép trang bị · giữ lâu để bỏ khỏi đội", @"Tap a unit to add items · long-press to remove");
    hint.font = TFTRoundedFont(12, UIFontWeightRegular);
    hint.textColor = UIColor.secondaryLabelColor;
    hint.numberOfLines = 0;
    [st addArrangedSubview:hint];
    _teamGrid = [TFTWrapView new];
    _teamGrid.tileW = 60; _teamGrid.tileH = 80; _teamGrid.gap = 8;
    [st addArrangedSubview:_teamGrid];

    [st addArrangedSubview:Section(TFTL(@"Lõi", @"Augments"))];
    _augButton = Pill(@"", @"sparkles", [UIColor colorWithWhite:1 alpha:0.10], self, @selector(pickAugs));
    [st addArrangedSubview:_augButton];
    [self refreshAugButton];

    UIStackView *actions = [[UIStackView alloc] initWithArrangedSubviews:@[
        Pill(TFTL(@"Lưu", @"Save"), @"square.and.arrow.down.fill", [UIColor colorWithRed:0.25 green:0.45 blue:0.95 alpha:1], self, @selector(save)),
        Pill(TFTL(@"Theo đội này", @"Follow"), @"sparkle", [UIColor colorWithRed:0.55 green:0.35 blue:0.95 alpha:1], self, @selector(follow)),
    ]];
    actions.distribution = UIStackViewDistributionFillEqually;
    actions.spacing = 10;
    [st addArrangedSubview:actions];
    [st setCustomSpacing:22 afterView:actions];

    // Chọn tướng
    [st addArrangedSubview:Section(TFTL(@"Chọn tướng", @"Pick champions"))];
    _search = [UITextField new];
    _search.placeholder = TFTL(@"Tìm tướng…", @"Search champions…");
    _search.font = TFTRoundedFont(15, UIFontWeightRegular);
    _search.textColor = UIColor.whiteColor;
    _search.backgroundColor = [UIColor colorWithWhite:1 alpha:0.06];
    _search.layer.cornerRadius = 10;
    _search.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 10)];
    _search.leftViewMode = UITextFieldViewModeAlways;
    _search.clearButtonMode = UITextFieldViewModeWhileEditing;
    [_search addTarget:self action:@selector(reloadChamps) forControlEvents:UIControlEventEditingChanged];
    [_search.heightAnchor constraintEqualToConstant:40].active = YES;
    [st addArrangedSubview:_search];
    _costSeg = [[UISegmentedControl alloc] initWithItems:@[TFTL(@"Tất cả", @"All"), @"1", @"2", @"3", @"4", @"5"]];
    _costSeg.selectedSegmentIndex = 0;
    [_costSeg addTarget:self action:@selector(reloadChamps) forControlEvents:UIControlEventValueChanged];
    [st addArrangedSubview:_costSeg];
    _champGrid = [TFTWrapView new];
    _champGrid.tileW = 56; _champGrid.tileH = 76; _champGrid.gap = 8;
    [st addArrangedSubview:_champGrid];

    [self reloadSaved];
    [self reloadTeam];
    [self reloadChamps];
    [TFTMetaStore.shared ensureLookup:^{ [self reloadChamps]; }];
}

- (void)refreshAugButton {
    UIButtonConfiguration *c = _augButton.configuration;
    NSMutableArray *n = [NSMutableArray array];
    for (NSDictionary *a in _augs) [n addObject:a[@"name"]];
    c.title = n.count ? [n componentsJoinedByString:@" · "] : TFTL(@"Chọn lõi cho đội (tuỳ chọn)", @"Pick augments (optional)");
    c.titleLineBreakMode = NSLineBreakByTruncatingTail;
    _augButton.configuration = c;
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

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)newComp {
    _compId = [@"custom:" stringByAppendingString:NSUUID.UUID.UUIDString];
    _nameField.text = TFTL(@"Đội của tôi", @"My comp");
    [_team removeAllObjects];
    [_augs removeAllObjects];
    [self refreshAugButton];
    [self reloadTeam];
    [self reloadChamps];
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
            [UIAction actionWithTitle:TFTL(@"Theo đội này", @"Follow") image:[UIImage systemImageNamed:@"sparkle"] identifier:nil handler:^(UIAction *a) {
                TFTMetaComp *x = [TFTMetaStore.shared compWithId:cid];
                if (x) [w followComp:x];
            }],
            [UIAction actionWithTitle:TFTL(@"Sửa", @"Edit") image:[UIImage systemImageNamed:@"pencil"] identifier:nil handler:^(UIAction *a) {
                TFTMetaComp *x = [TFTMetaStore.shared compWithId:cid];
                if (x) [w loadComp:x];
            }],
            [UIAction actionWithTitle:TFTL(@"Xoá", @"Delete") image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(UIAction *a) {
                [TFTMetaStore.shared deleteCustomComp:cid];
                [w reloadSaved];
            }],
        ]];
        b.showsMenuAsPrimaryAction = YES;
        [_savedStack addArrangedSubview:b];
    }
}

- (void)loadComp:(TFTMetaComp *)c {
    _compId = c.compId;
    _nameField.text = c.name;
    [_team removeAllObjects];
    for (TFTMetaUnit *u in c.units) [_team addObject:[TFTMetaUnit unitFromDictionary:[u dictionary]]];
    [_augs removeAllObjects];
    for (NSUInteger i = 0; i < c.augments.count; i++)
        [_augs addObject:@{@"name": c.augments[i], @"key": i < c.augmentKeys.count ? c.augmentKeys[i] : @""}];
    [self refreshAugButton];
    [self reloadSaved];
    [self reloadTeam];
    [self reloadChamps];
}

#pragma mark Đội

// Xếp ô tự động: tank/đấu sĩ hàng đầu, sát thủ 2 góc hàng cuối, carry hàng cuối.
- (void)autoPosition {
    NSArray *front = @[@3, @2, @4, @1, @5, @0, @6], *back = @[@24, @23, @25, @22, @26], *corners = @[@21, @27], *mid = @[@10, @9, @11, @8, @12, @7, @13];
    NSMutableSet *used = [NSMutableSet set];
    NSNumber *(^take)(NSArray *) = ^NSNumber *(NSArray *order) {
        for (NSNumber *n in order) if (![used containsObject:n]) { [used addObject:n]; return n; }
        return nil;
    };
    for (TFTMetaUnit *u in _team) {
        NSString *r = u.role ?: @"";
        NSNumber *p = nil;
        if ([r isEqualToString:@"tank"] || [r isEqualToString:@"fighter"]) p = take(front) ?: take(mid);
        else if ([r isEqualToString:@"assassin"]) p = take(corners) ?: take(back) ?: take(mid);
        else p = take(back) ?: take(corners) ?: take(mid);
        if (!p) p = take(front) ?: take(mid) ?: @(-1);
        u.pos = p.integerValue;
    }
}

- (void)reloadTeam {
    [self autoPosition];
    _board.units = _team;
    [_board setNeedsDisplay];
    NSInteger cost = 0;
    for (TFTMetaUnit *u in _team) cost += u.cost;
    _teamTitle.text = [NSString stringWithFormat:TFTL(@"Đội của bạn · %lu/10 tướng · %ld vàng", @"Your team · %lu/10 · %ld gold"), (unsigned long)_team.count, (long)cost];
    for (UIView *v in _teamGrid.subviews) [v removeFromSuperview];
    for (TFTMetaUnit *u in _team) {
        TFTPickTile *t = [[TFTPickTile alloc] initWithURL:u.imageURL title:u.name border:TFTCostColor(u.cost) side:60];
        t.key = u.key;
        [t setItems:u.items ?: @[]];
        [t addTarget:self action:@selector(teamTapped:) forControlEvents:UIControlEventTouchUpInside];
        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(teamLongPress:)];
        [t addGestureRecognizer:lp];
        [_teamGrid addSubview:t];
    }
    [_teamGrid setNeedsLayout];
    [_teamGrid invalidateIntrinsicContentSize];
}

- (TFTMetaUnit *)teamUnit:(NSString *)key {
    for (TFTMetaUnit *u in _team) if ([u.key isEqualToString:key]) return u;
    return nil;
}

- (void)teamTapped:(TFTPickTile *)t {
    TFTMetaUnit *u = [self teamUnit:t.key];
    if (!u) return;
    TFTItemPickerViewController *ip = [[TFTItemPickerViewController alloc] initWithUnit:u];
    __weak typeof(self) w = self;
    ip.onDone = ^(NSArray<TFTMetaItem *> *items) { u.items = items; [w reloadTeam]; };
    [self.navigationController pushViewController:ip animated:YES];
}

- (void)teamLongPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    TFTPickTile *t = (TFTPickTile *)g.view;
    TFTMetaUnit *u = [self teamUnit:t.key];
    if (u) [_team removeObject:u];
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [self reloadTeam];
    [self reloadChamps];
}

#pragma mark Chọn tướng

- (void)reloadChamps {
    for (UIView *v in _champGrid.subviews) [v removeFromSuperview];
    NSArray *all = [TFTMetaStore.shared allChampions];
    NSString *q = _search.text.lowercaseString ?: @"";
    NSInteger cost = _costSeg.selectedSegmentIndex;
    NSArray *sorted = [all sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSComparisonResult r = [a[@"cost"] compare:b[@"cost"]];
        return r != NSOrderedSame ? r : [a[@"name"] localizedCompare:b[@"name"]];
    }];
    if (!sorted.count) {
        UILabel *l = [UILabel new];
        l.text = TFTL(@"Đang tải danh sách tướng… (cần mạng lần đầu)", @"Loading champions… (needs internet the first time)");
        l.numberOfLines = 0;
        l.font = TFTRoundedFont(13, UIFontWeightRegular);
        l.textColor = UIColor.secondaryLabelColor;
        [_champGrid addSubview:l];
    }
    for (NSDictionary *c in sorted) {
        if (cost > 0 && [c[@"cost"] integerValue] != cost) continue;
        if (q.length && ![[c[@"name"] lowercaseString] containsString:q]) continue;
        NSString *url = [NSString stringWithFormat:@"https://cdn.metatft.com/file/metatft/champions/%@.png", [c[@"key"] lowercaseString]];
        TFTPickTile *t = [[TFTPickTile alloc] initWithURL:url title:c[@"name"] border:TFTCostColor([c[@"cost"] integerValue]) side:56];
        t.key = c[@"key"];
        t.picked = [self teamUnit:c[@"key"]] != nil;
        [t addTarget:self action:@selector(champTapped:) forControlEvents:UIControlEventTouchUpInside];
        [_champGrid addSubview:t];
    }
    [_champGrid setNeedsLayout];
    [_champGrid invalidateIntrinsicContentSize];
}

- (void)champTapped:(TFTPickTile *)t {
    TFTMetaUnit *have = [self teamUnit:t.key];
    if (have) { [_team removeObject:have]; }
    else {
        if (_team.count >= 10) { [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeWarning]; return; }
        for (NSDictionary *c in [TFTMetaStore.shared allChampions]) {
            if (![c[@"key"] isEqualToString:t.key]) continue;
            TFTMetaUnit *u = [TFTMetaUnit new];
            u.key = c[@"key"];
            u.name = c[@"name"];
            u.cost = [c[@"cost"] integerValue];
            u.star = 2;
            u.role = c[@"role"] ?: @"";
            u.unlock = @"";
            u.items = @[];
            u.imageURL = [NSString stringWithFormat:@"https://cdn.metatft.com/file/metatft/champions/%@.png", u.key.lowercaseString];
            [_team addObject:u];
            break;
        }
    }
    [[UISelectionFeedbackGenerator new] selectionChanged];
    t.picked = [self teamUnit:t.key] != nil;
    [self reloadTeam];
}

#pragma mark Lưu / theo

- (TFTMetaComp *)buildComp {
    TFTMetaComp *c = [TFTMetaComp new];
    c.compId = _compId;
    c.source = @"custom";
    NSString *name = [_nameField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    c.name = name.length ? name : TFTL(@"Đội của tôi", @"My comp");
    c.tier = @"";
    c.levelling = @"";
    c.tag = TFTL(@"Tự build", @"Custom");
    NSInteger cost = 0;
    for (TFTMetaUnit *u in _team) cost += u.cost;
    c.cost = cost;
    c.units = [_team copy];
    NSMutableArray *an = [NSMutableArray array], *ak = [NSMutableArray array];
    for (NSDictionary *a in _augs) { [an addObject:a[@"name"] ?: @""]; [ak addObject:a[@"key"] ?: @""]; }
    c.augments = an;
    c.augmentKeys = ak;
    c.traits = @[];
    return c;
}

- (BOOL)save {
    if (_team.count < 3) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:TFTL(@"Chưa đủ tướng", @"Not enough units")
                                                                   message:TFTL(@"Chọn ít nhất 3 tướng cho đội.", @"Pick at least 3 champions.")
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

- (void)follow {
    if (![self save]) return;
    [self followComp:[self buildComp]];
}

- (void)followComp:(TFTMetaComp *)c {
    [NSNotificationCenter.defaultCenter postNotificationName:TFTFollowCompNotification object:c];
    [self dismissViewControllerAnimated:YES completion:nil];
}
@end
