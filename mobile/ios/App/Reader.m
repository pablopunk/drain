// The open mail's screen: what it is about above, the web view below, what to do with it in the
// toolbar. UIKit pushes it, and its swipe from the left edge takes it back.
#import "Chrome.h"

@interface DrainReader ()
@property(nonatomic) UIView *body;
@property(nonatomic) UILabel *subject, *from, *details, *line;
@property(nonatomic) UIButton *images;
@property(nonatomic) UIStackView *files;
@property(nonatomic) NSDictionary *mail;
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

    UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[ self.subject, self.from, self.details, self.images, self.files ]];
    head.axis = UILayoutConstraintAxisVertical;
    head.spacing = 4;
    head.translatesAutoresizingMaskIntoConstraints = NO;
    self.body = [UIView new];
    self.body.translatesAutoresizingMaskIntoConstraints = NO;
    self.body.clipsToBounds = YES;
    self.line.translatesAutoresizingMaskIntoConstraints = NO;
    UIView *rule = [UIView new];
    rule.backgroundColor = UIColor.separatorColor;
    rule.translatesAutoresizingMaskIntoConstraints = NO;
    for (UIView *view in @[ head, rule, self.body, self.line ]) [self.view addSubview:view];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [head.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [head.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [head.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [rule.topAnchor constraintEqualToAnchor:head.bottomAnchor constant:10],
        [rule.leadingAnchor constraintEqualToAnchor:head.leadingAnchor],
        [rule.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [rule.heightAnchor constraintEqualToConstant:1 / UIScreen.mainScreen.scale],
        [self.body.topAnchor constraintEqualToAnchor:rule.bottomAnchor],
        [self.body.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [self.body.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [self.body.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [self.line.topAnchor constraintEqualToAnchor:rule.bottomAnchor constant:16],
        [self.line.leadingAnchor constraintEqualToAnchor:head.leadingAnchor],
        [self.line.trailingAnchor constraintEqualToAnchor:head.trailingAnchor],
    ]];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // A swipe right across the mail archives it, so only the edge's goes back.
    if (@available(iOS 26.0, *)) self.navigationController.interactiveContentPopGestureRecognizer.enabled = NO;
}

- (void)more { DrainAct(@"details"); }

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
