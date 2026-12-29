// The open mail's screen: what it is about above the mail and scrolling with it, what to do with it
// in the toolbar. UIKit pushes it, and its swipe from the left edge takes it back.
#import "Chrome.h"
#import <WebKit/WebKit.h>

@interface DrainReader ()
@property(nonatomic) UIView *body;
@property(nonatomic) UILabel *subject, *from, *details, *line;
@property(nonatomic) UIButton *images;
@property(nonatomic) UIStackView *files;
@property(nonatomic) NSDictionary *mail;
@property(nonatomic) UIView *head;
@property(nonatomic) UIStackView *column, *tags;
@property(nonatomic, weak) WKWebView *page;
/// The reader has scrolled: until then the page stays at its top, whatever its size does.
@property(nonatomic) BOOL touched;
@property(nonatomic) NSLayoutConstraint *lineTop;
@end

static UILabel *label(UIFontTextStyle style, UIColor *color, NSInteger lines) {
    UILabel *out = [UILabel new];
    out.font = [UIFont preferredFontForTextStyle:style];
    out.adjustsFontForContentSizeCategory = YES;
    out.textColor = color;
    out.numberOfLines = lines;
    return out;
}

static UIBarButtonItem *tool(NSString *symbol, NSString *name, NSString *act) {
    UIBarButtonItem *item = [[UIBarButtonItem alloc] initWithPrimaryAction:
        [UIAction actionWithTitle:@"" image:[UIImage systemImageNamed:symbol] identifier:nil
                          handler:^(UIAction *a) { DrainAct(act); }]];
    item.accessibilityLabel = name;
    return item;
}

@implementation DrainReader

- (instancetype)init {
    if (!(self = [super init])) return nil;
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    [self loadViewIfNeeded];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.subject = label(UIFontTextStyleTitle3, UIColor.labelColor, 2);
    self.subject.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle3
                                          compatibleWithTraitCollection:self.traitCollection];
    UIFontDescriptor *bold = [self.subject.font.fontDescriptor fontDescriptorWithSymbolicTraits:UIFontDescriptorTraitBold];
    self.subject.font = [UIFont fontWithDescriptor:bold size:0];
    self.from = label(UIFontTextStyleSubheadline, UIColor.secondaryLabelColor, 1);
    self.from.userInteractionEnabled = YES;
    [self.from addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(more)]];
    self.details = label(UIFontTextStyleFootnote, UIColor.secondaryLabelColor, 0);
    UIButtonConfiguration *plain = UIButtonConfiguration.plainButtonConfiguration;
    plain.contentInsets = NSDirectionalEdgeInsetsMake(10, 0, 10, 0);
    self.images = [UIButton buttonWithConfiguration:plain primaryAction:[UIAction actionWithHandler:^(UIAction *a) { DrainAct(@"images"); }]];
    self.images.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    self.files = [UIStackView new];
    self.files.spacing = 8;
    self.files.alignment = UIStackViewAlignmentLeading;
    self.files.axis = UILayoutConstraintAxisVertical;
    self.line = label(UIFontTextStyleBody, UIColor.secondaryLabelColor, 0);

    self.tags = [UIStackView new];
    self.tags.spacing = 6;
    self.tags.alignment = UIStackViewAlignmentCenter;
    self.column = [[UIStackView alloc] initWithArrangedSubviews:@[ self.subject, self.from, self.tags, self.details, self.images, self.files ]];
    self.column.axis = UILayoutConstraintAxisVertical;
    self.column.alignment = UIStackViewAlignmentLeading;
    self.column.spacing = 4;
    self.column.translatesAutoresizingMaskIntoConstraints = NO;
    UIView *rule = [UIView new];
    rule.backgroundColor = UIColor.separatorColor;
    rule.translatesAutoresizingMaskIntoConstraints = NO;
    self.head = [UIView new];
    [self.head addSubview:self.column];
    [self.head addSubview:rule];
    NSLayoutConstraint *foot = [rule.bottomAnchor constraintEqualToAnchor:self.head.bottomAnchor];
    foot.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [self.column.topAnchor constraintEqualToAnchor:self.head.topAnchor constant:8],
        [self.column.leadingAnchor constraintEqualToAnchor:self.head.leadingAnchor constant:16],
        [self.column.trailingAnchor constraintEqualToAnchor:self.head.trailingAnchor constant:-16],
        [rule.topAnchor constraintEqualToAnchor:self.column.bottomAnchor constant:10],
        [rule.leadingAnchor constraintEqualToAnchor:self.column.leadingAnchor],
        [rule.trailingAnchor constraintEqualToAnchor:self.head.trailingAnchor],
        [rule.heightAnchor constraintEqualToConstant:1 / UIScreen.mainScreen.scale],
        foot,
    ]];
    self.body = [UIView new];
    self.body.translatesAutoresizingMaskIntoConstraints = NO;
    self.body.clipsToBounds = YES;
    self.line.translatesAutoresizingMaskIntoConstraints = NO;
    for (UIView *view in @[ self.body, self.head, self.line ]) [self.view addSubview:view];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    self.lineTop = [self.line.topAnchor constraintEqualToAnchor:safe.topAnchor];
    [NSLayoutConstraint activateConstraints:@[
        [self.body.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.body.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [self.body.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [self.body.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        self.lineTop,
        [self.line.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [self.line.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
    ]];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // A swipe right across the mail archives it, so only the edge's goes back.
    if (@available(iOS 26.0, *)) self.navigationController.interactiveContentPopGestureRecognizer.enabled = NO;
}

- (void)more { DrainAct(@"details"); }

// ---- what the mail is about ----

- (CGFloat)headHeight {
    CGSize fit = CGSizeMake(self.view.safeAreaLayoutGuide.layoutFrame.size.width, UILayoutFittingCompressedSize.height);
    return ceil([self.head systemLayoutSizeFittingSize:fit withHorizontalFittingPriority:UILayoutPriorityRequired
                               verticalFittingPriority:UILayoutPriorityFittingSizeLevel].height);
}

/// Above the page inside its scroll view, or on the screen itself while there is no page.
- (void)placeHead {
    CGFloat tall = [self headHeight], wide = self.view.safeAreaLayoutGuide.layoutFrame.size.width;
    UIScrollView *scroll = self.page.scrollView;
    self.lineTop.constant = tall + 16;
    if (!scroll) {
        CGRect safe = self.view.safeAreaLayoutGuide.layoutFrame;
        if (self.head.superview != self.view) [self.view addSubview:self.head];
        self.head.frame = CGRectMake(safe.origin.x, safe.origin.y, wide, tall);
        return;
    }
    if (self.head.superview != scroll) [scroll addSubview:self.head];
    self.head.frame = CGRectMake(scroll.contentOffset.x, -tall, wide, tall);
    UIEdgeInsets inset = scroll.contentInset;
    if (inset.top == tall) return;
    BOOL top = !self.touched || scroll.contentOffset.y <= -scroll.adjustedContentInset.top + 1;
    inset.top = tall;
    scroll.contentInset = inset;
    if (top) [self toTop];
}

- (void)toTop {
    UIScrollView *scroll = self.page.scrollView;
    CGPoint at = CGPointMake(scroll.contentOffset.x, -scroll.adjustedContentInset.top);
    if (!CGPointEqualToPoint(at, scroll.contentOffset)) scroll.contentOffset = at;
}

- (void)adopt:(WKWebView *)page {
    [self reclaim];
    self.page = page;
    self.line.hidden = YES;
    self.touched = NO;
    [page.scrollView addObserver:self forKeyPath:@"contentOffset" options:0 context:NULL];
    [page.scrollView addObserver:self forKeyPath:@"contentSize" options:0 context:NULL];
    [self placeHead];
    [self toTop];
    [self setContentScrollView:page.scrollView forEdge:NSDirectionalRectEdgeAll];
}

- (void)reclaim {
    if (!self.page) return;
    [self.page.scrollView removeObserver:self forKeyPath:@"contentOffset"];
    [self.page.scrollView removeObserver:self forKeyPath:@"contentSize"];
    self.page = nil;
    self.line.hidden = NO;
    [self placeHead];
}

- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    UIScrollView *scroll = object;
    if (scroll.dragging || scroll.zooming) self.touched = YES;
    if ([path isEqualToString:@"contentSize"] && !self.touched) [self toTop];
    // A mail wider than the screen scrolls sideways; what it is about stays.
    CGRect frame = self.head.frame;
    frame.origin.x = scroll.contentOffset.x;
    self.head.frame = frame;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self placeHead];
}

/// A label of Gmail's, in its colours.
- (UIView *)tag:(NSDictionary *)label {
    UIButtonConfiguration *look = UIButtonConfiguration.filledButtonConfiguration;
    look.title = label[@"name"];
    look.contentInsets = NSDirectionalEdgeInsetsMake(2, 6, 2, 6);
    look.background.cornerRadius = 4;
    look.cornerStyle = UIButtonConfigurationCornerStyleFixed;
    look.titleTextAttributesTransformer = ^(NSDictionary<NSAttributedStringKey, id> *in) {
        NSMutableDictionary *out = [in mutableCopy];
        out[NSFontAttributeName] = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
        return out;
    };
    look.baseBackgroundColor = [self hex:label[@"bg"]] ?: UIColor.tertiarySystemFillColor;
    look.baseForegroundColor = [self hex:label[@"fg"]] ?: UIColor.labelColor;
    UIButton *out = [UIButton buttonWithConfiguration:look primaryAction:nil];
    out.userInteractionEnabled = NO;
    out.accessibilityTraits = UIAccessibilityTraitStaticText;
    return out;
}

- (UIColor *)hex:(NSString *)text {
    unsigned value = 0;
    if (text.length != 7 || ![[NSScanner scannerWithString:[text substringFromIndex:1]] scanHexInt:&value]) return nil;
    return [UIColor colorWithRed:(value >> 16) / 255.0 green:(value >> 8 & 255) / 255.0 blue:(value & 255) / 255.0 alpha:1];
}

- (void)show:(NSDictionary *)mail {
    if ([mail isEqualToDictionary:self.mail]) return;
    self.mail = mail;
    self.navigationItem.title = mail[@"place"];
    self.subject.text = mail[@"subject"];
    self.from.text = [NSString stringWithFormat:@"%@ · %@", mail[@"from"], mail[@"when"]];
    NSArray<NSString *> *details = mail[@"details"];
    self.details.text = [details componentsJoinedByString:@"\n"];
    self.details.hidden = !details.count;
    NSString *images = mail[@"images"];
    UIButtonConfiguration *look = self.images.configuration;
    look.title = images;
    self.images.configuration = look;
    self.images.hidden = !images.length;
    self.line.text = mail[@"line"];
    for (UIView *view in self.files.arrangedSubviews) [view removeFromSuperview];
    [(NSArray<NSString *> *)mail[@"files"] enumerateObjectsUsingBlock:^(NSString *name, NSUInteger i, BOOL *stop) {
        UIButtonConfiguration *chip = UIButtonConfiguration.grayButtonConfiguration;
        chip.title = name;
        chip.image = [UIImage systemImageNamed:@"paperclip"];
        chip.imagePadding = 6;
        chip.titleLineBreakMode = NSLineBreakByTruncatingMiddle;
        [self.files addArrangedSubview:[UIButton buttonWithConfiguration:chip primaryAction:[UIAction actionWithHandler:^(UIAction *a) {
            DrainActOn(@"attachment", [NSString stringWithFormat:@"%lu", (unsigned long)i]);
        }]]];
    }];
    self.files.hidden = !self.files.arrangedSubviews.count;
    for (UIView *view in self.tags.arrangedSubviews) [view removeFromSuperview];
    for (NSDictionary *label in mail[@"labels"]) [self.tags addArrangedSubview:[self tag:label]];
    self.tags.hidden = !self.tags.arrangedSubviews.count;
    [self placeHead];
    BOOL unread = [mail[@"unread"] boolValue];
    UIBarButtonItem *room = [UIBarButtonItem flexibleSpaceItem];
    self.toolbarItems = @[
        tool(@"archivebox", @"archive", @"archive"), room,
        tool(@"clock", @"later", @"later"), [UIBarButtonItem flexibleSpaceItem],
        tool(unread ? @"envelope.open" : @"envelope.badge", unread ? @"read" : @"unread", @"read"), [UIBarButtonItem flexibleSpaceItem],
        tool(@"chevron.down", @"next", @"next"),
    ];
}

@end

DrainReader *DrainReaderScreen(void) {
    static DrainReader *kept;
    if (!kept) kept = [DrainReader new];
    return kept;
}
