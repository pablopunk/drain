// The list screen's frame: the navigation bar, search, tabs, the selection's
// toolbar, the undo toast, and moving between the screens.
#import "Chrome.h"
#import "Scroll.h"
#import "Tabs.h"

UIColor *DrainAccent(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        return t.userInterfaceStyle == UIUserInterfaceStyleLight
            ? [UIColor colorWithRed:0xd4 / 255.0 green:0x2a / 255.0 blue:0x3c / 255.0 alpha:1]
            : [UIColor colorWithRed:0xff / 255.0 green:0x59 / 255.0 blue:0x65 / 255.0 alpha:1];
    }];
}

void DrainAct(NSString *name) { DrainTell(DrainInAction, name); }
void DrainActOn(NSString *name, NSString *argument) {
    DrainTell(DrainInAction, [NSString stringWithFormat:@"%@\n%@", name, argument]);
}

void DrainHaptic(NSString *kind) {
    static UIImpactFeedbackGenerator *light, *medium;
    static UISelectionFeedbackGenerator *tick;
    if (!tick) {
        light = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        medium = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
        tick = [UISelectionFeedbackGenerator new];
    }
    if ([kind isEqualToString:@"row"]) [tick selectionChanged];
    else if ([kind isEqualToString:@"edge"]) [light impactOccurred];
    else [medium impactOccurred];
}

static UIBarButtonItem *button(NSString *symbol, NSString *label, void (^used)(void)) {
    UIBarButtonItem *item = [[UIBarButtonItem alloc] initWithPrimaryAction:
        [UIAction actionWithTitle:@"" image:[UIImage systemImageNamed:symbol] identifier:nil
                          handler:^(UIAction *a) { used(); }]];
    item.accessibilityLabel = label;
    return item;
}

@interface DrainList : NSObject <UIScrollViewDelegate, UINavigationControllerDelegate, UISearchControllerDelegate, UISearchBarDelegate>
@property(nonatomic) UIViewController *screen;
@property(nonatomic) UINavigationController *nav;
@property(nonatomic) DrainScroll *scroll;
@property(nonatomic) NSArray<NSLayoutConstraint *> *full, *beside;
@property(nonatomic) UILabel *count;
@property(nonatomic) UISearchController *search;
@property(nonatomic) DrainSettings *settings;
@property(nonatomic) DrainTabs *tabs;
@property(nonatomic) NSLayoutConstraint *tabsTall;
@property(nonatomic) UILabel *name;
@property(nonatomic) UIView *welcome;
@property(nonatomic) UILabel *said;
@property(nonatomic) UIButton *signIn, *scan, *cancel, *forget, *again;
@property(nonatomic) UIActivityIndicatorView *waiting;
@property(nonatomic) UIButton *news;
@property(nonatomic) NSLayoutConstraint *tabsFoot;
@property(nonatomic) UIVisualEffectView *toast;
@property(nonatomic) UILabel *note;
@property(nonatomic) UIButton *undo;
@property(nonatomic) NSDictionary *state;
@property(nonatomic) NSString *key, *reported;
@property(nonatomic) NSMutableDictionary<NSString *, NSNumber *> *places;
@property(nonatomic) NSTimeInterval pulled;
@property(nonatomic) double owed;
/// The screen the user is going back from, until Blood has closed it.
@property(nonatomic) NSString *leaving;
@property(nonatomic) BOOL stepping;
@end

static DrainList *list;

@implementation DrainList

- (instancetype)initWithScreen:(UIViewController *)screen {
    if (!(self = [super init])) return nil;
    _screen = screen;
    _places = [NSMutableDictionary dictionary];
    _nav = [[UINavigationController alloc] initWithRootViewController:screen];
    _nav.delegate = self;
    _nav.view.tintColor = DrainAccent();
    screen.definesPresentationContext = YES;

    UINavigationItem *item = screen.navigationItem;
    // The screen keeps its name, for VoiceOver and the way back, and shows none.
    item.title = @"drain";
    _name = [UILabel new];
    _name.accessibilityLabel = @"drain";
    _name.isAccessibilityElement = YES;
    _name.accessibilityTraits = UIAccessibilityTraitHeader;
    item.titleView = _name;
    UINavigationBarAppearance *clear = [UINavigationBarAppearance new];
    [clear configureWithTransparentBackground];
    clear.titleTextAttributes = @{NSForegroundColorAttributeName : DrainAccent()};
    UINavigationBarAppearance *filled = [UINavigationBarAppearance new];
    [filled configureWithDefaultBackground];
    filled.titleTextAttributes = clear.titleTextAttributes;
    item.scrollEdgeAppearance = clear;
    item.standardAppearance = filled;

    _search = [[UISearchController alloc] initWithSearchResultsController:nil];
    _search.obscuresBackgroundDuringPresentation = NO;
    _search.delegate = self;
    _search.searchBar.delegate = self;
    _search.searchBar.placeholder = @"search mail";
    _search.searchBar.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _search.searchBar.autocorrectionType = UITextAutocorrectionTypeNo;
    return self;
}

/// Whether the system stacks the bars down a side of the screen, as on the iPhone Duo folded.
- (BOOL)side {
    if (@available(iOS 27.1, *)) return self.screen.traitCollection.verticalBarEdge != UIVerticalBarEdgeUnspecified;
    return NO;
}

- (void)host:(UIView *)surface {
    UIView *root = self.screen.view;
    self.scroll = [[DrainScroll alloc] initWithFrame:root.bounds];
    self.scroll.translatesAutoresizingMaskIntoConstraints = NO;
    self.scroll.delegate = self;
    [surface removeFromSuperview];
    surface.translatesAutoresizingMaskIntoConstraints = YES;
    surface.layer.zPosition = -1;
    [self.scroll addSubview:surface];
    self.scroll.surface = surface;
    [root addSubview:self.scroll];
    // Beside a column of bars the list ends before it, and otherwise runs edge to edge.
    UILayoutGuide *safe = root.safeAreaLayoutGuide;
    self.full = @[ [self.scroll.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
                   [self.scroll.trailingAnchor constraintEqualToAnchor:root.trailingAnchor] ];
    self.beside = @[ [self.scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
                     [self.scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor] ];
    [NSLayoutConstraint activateConstraints:@[ [self.scroll.topAnchor constraintEqualToAnchor:root.topAnchor],
                                               [self.scroll.bottomAnchor constraintEqualToAnchor:root.bottomAnchor] ]];
    [NSLayoutConstraint activateConstraints:self.side ? self.beside : self.full];
    if (@available(iOS 27.1, *)) {
        __weak DrainList *me = self;
        [self.screen registerForTraitChanges:UITraitCollection.systemTraitsAffectingVerticalBarEdge
                                 withHandler:^(UIViewController *screen, UITraitCollection *before) {
            [NSLayoutConstraint deactivateConstraints:me.side ? me.full : me.beside];
            [NSLayoutConstraint activateConstraints:me.side ? me.beside : me.full];
            if (me.state) [me show:me.state];
        }];
    }
    [self.screen setContentScrollView:self.scroll forEdge:NSDirectionalRectEdgeAll];
    [self build];
    UIRefreshControl *pull = [UIRefreshControl new];
    [pull addTarget:self action:@selector(refresh) forControlEvents:UIControlEventValueChanged];
    self.scroll.refreshControl = pull;
}

- (void)build {
    UIView *root = self.screen.view;
    UILayoutGuide *safe = root.safeAreaLayoutGuide;

    self.tabs = [DrainTabs new];
    self.tabs.translatesAutoresizingMaskIntoConstraints = NO;
    self.tabs.hidden = YES;
    self.tabs.picked = ^(NSInteger i) { DrainActOn(@"tab", [NSString stringWithFormat:@"%ld", (long)i]); };
    // The first two tabs are All and Later: a category's place is two less than its tab's.
    self.tabs.reordered = ^(NSInteger from, NSInteger to) {
        DrainActOn(@"move_category", [NSString stringWithFormat:@"%ld\n%ld", (long)from - 2, (long)to - 2]);
    };
    __weak DrainList *me = self;
    self.tabs.grew = ^{ if (me.state) [me bars:me.state]; };
    [root addSubview:self.tabs];
    // Rows going under the tabs fade as they do under the bar.
    if (@available(iOS 26.0, *)) {
        UIScrollEdgeElementContainerInteraction *edge = [UIScrollEdgeElementContainerInteraction new];
        edge.scrollView = self.scroll;
        edge.edge = UIRectEdgeTop;
        [self.tabs addInteraction:edge];
    }

    // Beside the column there is no bar to hold the count, so it takes the tabs' place.
    self.count = [UILabel new];
    self.count.translatesAutoresizingMaskIntoConstraints = NO;
    self.count.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    self.count.adjustsFontForContentSizeCategory = YES;
    self.count.textColor = DrainAccent();
    self.count.hidden = YES;
    [root addSubview:self.count];
    [NSLayoutConstraint activateConstraints:@[
        [self.count.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [self.count.bottomAnchor constraintEqualToAnchor:safe.topAnchor constant:-16],
    ]];

    UIButtonConfiguration *look = UIButtonConfiguration.grayButtonConfiguration;
    if (@available(iOS 26.0, *)) look = UIButtonConfiguration.glassButtonConfiguration;
    look.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    look.titleLineBreakMode = NSLineBreakByTruncatingTail;
    self.news = [UIButton buttonWithConfiguration:look primaryAction:[UIAction actionWithHandler:^(UIAction *a) { DrainAct(@"news"); }]];
    self.news.translatesAutoresizingMaskIntoConstraints = NO;
    self.news.hidden = YES;
    self.news.accessibilityIdentifier = @"news";
    [root addSubview:self.news];

    UIVisualEffect *glass = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterial];
    if (@available(iOS 26.0, *)) glass = [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
    self.toast = [[UIVisualEffectView alloc] initWithEffect:glass];
    self.toast.translatesAutoresizingMaskIntoConstraints = NO;
    self.toast.layer.cornerRadius = 24;
    self.toast.clipsToBounds = YES;
    self.note = [UILabel new];
    self.note.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    self.note.adjustsFontForContentSizeCategory = YES;
    UIButtonConfiguration *plain = UIButtonConfiguration.plainButtonConfiguration;
    plain.title = @"Undo";
    self.undo = [UIButton buttonWithConfiguration:plain primaryAction:[UIAction actionWithHandler:^(UIAction *a) { DrainAct(@"undo"); }]];
    UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[ self.note, self.undo ]];
    line.translatesAutoresizingMaskIntoConstraints = NO;
    line.alignment = UIStackViewAlignmentCenter;
    [self.undo setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.undo setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.toast.contentView addSubview:line];
    self.toast.hidden = YES;

    self.tabsFoot = [self.tabs.bottomAnchor constraintEqualToAnchor:safe.topAnchor];
    self.tabsTall = [self.tabs.heightAnchor constraintEqualToConstant:self.tabs.height];
    [NSLayoutConstraint activateConstraints:@[
        // Both under the bar, in the room `additionalSafeAreaInsets` keeps for them.
        self.tabsFoot,
        self.tabsTall,
        // Side to side, so that more of them run off the screen's edge.
        [self.tabs.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [self.tabs.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [self.news.bottomAnchor constraintEqualToAnchor:safe.topAnchor constant:-4],
        [self.news.centerXAnchor constraintEqualToAnchor:self.scroll.centerXAnchor],
        [self.news.widthAnchor constraintLessThanOrEqualToAnchor:self.scroll.widthAnchor constant:-32],
        [line.leadingAnchor constraintEqualToAnchor:self.toast.contentView.leadingAnchor constant:20],
        [line.trailingAnchor constraintEqualToAnchor:self.toast.contentView.trailingAnchor constant:-8],
        [line.topAnchor constraintEqualToAnchor:self.toast.contentView.topAnchor],
        [line.bottomAnchor constraintEqualToAnchor:self.toast.contentView.bottomAnchor],
        [self.toast.heightAnchor constraintEqualToConstant:48],
    ]];
}

/// The toast sits above whatever is at the bottom of the screen on top.
- (void)placeToast {
    UIView *root = self.nav.topViewController.view;
    if (self.toast.superview == root) return;
    [self.toast removeFromSuperview];
    [root addSubview:self.toast];
    [NSLayoutConstraint activateConstraints:@[
        [self.toast.bottomAnchor constraintEqualToAnchor:root.safeAreaLayoutGuide.bottomAnchor constant:-8],
        [self.toast.leadingAnchor constraintEqualToAnchor:root.safeAreaLayoutGuide.leadingAnchor constant:16],
        [self.toast.trailingAnchor constraintEqualToAnchor:root.safeAreaLayoutGuide.trailingAnchor constant:-16],
    ]];
}

- (void)toast:(NSString *)text undo:(BOOL)undo {
    BOOL shown = text.length > 0;
    [self placeToast];
    if (shown) {
        self.note.text = text;
        self.undo.hidden = !undo;
    }
    if (shown == !self.toast.hidden && self.toast.alpha == (shown ? 1 : 0)) return;
    BOOL still = UIAccessibilityIsReduceMotionEnabled();
    if (shown && self.toast.hidden) {
        self.toast.hidden = NO;
        self.toast.alpha = 0;
        self.toast.transform = still ? CGAffineTransformIdentity : CGAffineTransformMakeTranslation(0, 24);
    }
    [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0
                        options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        self.toast.alpha = shown ? 1 : 0;
        self.toast.transform = shown || still ? CGAffineTransformIdentity : CGAffineTransformMakeTranslation(0, 24);
    } completion:^(BOOL done) {
        if (done && ![self.state[@"toast"] length]) self.toast.hidden = YES;
    }];
}

// ---- signed out ----

static UIButton *welcomeButton(UIButtonConfiguration *look, NSString *title, NSString *act) {
    look.title = title;
    look.buttonSize = UIButtonConfigurationSizeLarge;
    return [UIButton buttonWithConfiguration:look primaryAction:[UIAction actionWithHandler:^(UIAction *a) { DrainAct(act); }]];
}

- (void)welcomed:(NSDictionary *)state {
    BOOL shown = [state[@"screen"] isEqualToString:@"welcome"];
    if (shown && !self.welcome) {
        UIView *root = self.screen.view;
        self.welcome = [[UIView alloc] initWithFrame:root.bounds];
        self.welcome.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.welcome.backgroundColor = UIColor.systemBackgroundColor;
        [root addSubview:self.welcome];
        UILabel *name = [UILabel new];
        name.text = @"drain";
        name.textColor = DrainAccent();
        name.font = [UIFontMetrics.defaultMetrics scaledFontForFont:[UIFont systemFontOfSize:40 weight:UIFontWeightBold]];
        self.said = [UILabel new];
        self.said.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        self.said.textColor = UIColor.secondaryLabelColor;
        self.said.numberOfLines = 0;
        for (UILabel *label in @[ name, self.said ]) label.textAlignment = NSTextAlignmentCenter;
        self.signIn = welcomeButton(UIButtonConfiguration.filledButtonConfiguration, @"Sign in with Google", @"signin_google");
        self.scan = welcomeButton(UIButtonConfiguration.grayButtonConfiguration, @"Scan from another device", @"scan");
        self.cancel = welcomeButton(UIButtonConfiguration.grayButtonConfiguration, @"Cancel", @"cancel_signin");
        self.forget = welcomeButton(UIButtonConfiguration.grayButtonConfiguration, @"Remove", @"forget");
        self.again = welcomeButton(UIButtonConfiguration.filledButtonConfiguration, @"Try again", @"retry");
        self.waiting = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[ name, self.said, self.waiting, self.signIn, self.scan, self.cancel, self.forget, self.again ]];
        all.axis = UILayoutConstraintAxisVertical;
        all.spacing = 14;
        [all setCustomSpacing:28 afterView:self.said];
        all.translatesAutoresizingMaskIntoConstraints = NO;
        [self.welcome addSubview:all];
        [NSLayoutConstraint activateConstraints:@[
            [all.centerYAnchor constraintEqualToAnchor:self.welcome.centerYAnchor],
            [all.leadingAnchor constraintEqualToAnchor:self.welcome.layoutMarginsGuide.leadingAnchor constant:24],
            [all.trailingAnchor constraintEqualToAnchor:self.welcome.layoutMarginsGuide.trailingAnchor constant:-24],
        ]];
    }
    self.welcome.hidden = !shown;
    if (!shown) return;
    NSString *stage = state[@"stage"];
    self.said.text = state[@"said"];
    self.said.hidden = ![state[@"said"] length];
    BOOL refused = [stage isEqualToString:@"refused"], out = refused || [stage isEqualToString:@"signin"];
    self.signIn.hidden = !out;
    UIButtonConfiguration *look = self.signIn.configuration;
    look.title = refused ? @"Sign in again" : @"Sign in with Google";
    self.signIn.configuration = look;
    self.forget.hidden = !refused;
    self.again.hidden = ![stage isEqualToString:@"failed"];
    self.scan.hidden = !out || ![state[@"scan"] boolValue];
    self.cancel.hidden = ![stage isEqualToString:@"signingin"];
    if ([stage isEqualToString:@"wait"]) [self.waiting startAnimating];
    else [self.waiting stopAnimating];
    self.waiting.hidden = ![stage isEqualToString:@"wait"];
}

// ---- where the list is ----

- (CGFloat)rest { return -self.scroll.adjustedContentInset.top; }

- (void)report {
    UIEdgeInsets in = self.scroll.adjustedContentInset;
    CGFloat scale = MIN(1.35, MAX(0.9, [UIFontMetrics.defaultMetrics scaledValueForValue:17] / 17));
    NSString *at = [NSString stringWithFormat:@"%ld %ld %ld %ld", lrint(-self.scroll.contentOffset.y * 100),
        lrint(in.top * 100), lrint((self.scroll.bounds.size.height - in.bottom) * 100), lrint(scale * 100)];
    if ([at isEqualToString:self.reported]) return;
    if (!DrainSendNow(DrainInScroll, at)) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 16 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [self report]; });
        return;
    }
    self.reported = at;
    // Drawn now, with this frame of UIKit's; a swipe's own scrolling waits for the display link.
    if (!self.stepping) DrainTick();
}

- (void)scrollViewDidScroll:(UIScrollView *)scroll { [self report]; }
- (void)scrollViewDidChangeAdjustedContentInset:(UIScrollView *)scroll { [self report]; }

- (void)scrollBy:(double)points {
    self.owed += points;
    CGFloat pixel = 1 / self.scroll.traitCollection.displayScale;
    double whole = trunc(self.owed / pixel) * pixel;
    if (whole == 0) return;
    self.owed -= whole;
    CGFloat end = MAX(self.rest, self.scroll.contentSize.height + self.scroll.adjustedContentInset.bottom - self.scroll.bounds.size.height);
    CGFloat y = MIN(end, MAX(self.rest, self.scroll.contentOffset.y + whole));
    self.stepping = YES;
    self.scroll.contentOffset = CGPointMake(0, y);
    self.stepping = NO;
}

- (void)refresh {
    self.pulled = CACurrentMediaTime();
    DrainAct(@"refresh");
    [self endPull];
}

/// The spinner stays a moment, and as long as a sync is under way.
- (void)endPull {
    if (!self.scroll.refreshControl.refreshing) return;
    if (CACurrentMediaTime() - self.pulled >= 0.8 && ![self.state[@"syncing"] boolValue]) {
        [self.scroll.refreshControl endRefreshing];
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 200 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [self endPull]; });
}

// ---- the bars ----

- (void)willPresentSearchController:(UISearchController *)search { DrainAct(@"search_open"); }
- (void)willDismissSearchController:(UISearchController *)search { DrainAct(@"search_close"); }
// Tapped again over its results, the field starts another search.
- (void)searchBarTextDidBeginEditing:(UISearchBar *)bar { DrainAct(@"search_open"); }
- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text { if (self.search.active) DrainActOn(@"search_input", text); }
- (void)searchBarSearchButtonClicked:(UISearchBar *)bar {
    NSString *text = bar.text ?: @"";
    [bar resignFirstResponder];
    DrainActOn(@"search_submit", text);
}

- (void)bars:(NSDictionary *)state {
    UINavigationItem *item = self.screen.navigationItem;
    NSInteger picked = [state[@"selected"] integerValue];
    BOOL searching = [state[@"searching"] boolValue];
    item.title = picked ? [NSString stringWithFormat:@"%ld selected", (long)picked] : @"drain";
    item.titleView = picked ? nil : self.name;
    item.backButtonTitle = state[@"back"];

    NSString *mode = picked ? (searching ? @"picked-search" : @"picked") : @"plain";
    BOOL side = self.side;
    if (side) mode = [mode stringByAppendingString:@"-side"];
    static NSString *shown;
    if (![mode isEqualToString:shown]) {
        shown = mode;
        if (picked) {
            item.leftBarButtonItems = @[ button(@"xmark", @"Clear selection", ^{ DrainAct(@"clear"); }) ];
            NSMutableArray *right = [NSMutableArray arrayWithObject:button(@"checklist.checked", @"Select all", ^{ DrainAct(@"all"); })];
            if (!searching) [right addObject:button(@"person.2", @"Select same sender", ^{ DrainAct(@"sender"); })];
            item.rightBarButtonItems = right;
        } else {
            item.leftBarButtonItems = @[ button(@"gearshape", @"Settings", ^{ DrainAct(@"settings"); }) ];
            item.rightBarButtonItems = nil;
        }
        item.searchController = picked && !searching ? nil : self.search;
        item.hidesSearchBarWhenScrolling = NO;
        if (@available(iOS 26.0, *)) {
            item.preferredSearchBarPlacement = UINavigationItemSearchBarPlacementIntegratedButton;
            item.searchBarPlacementAllowsToolbarIntegration = side;
        }
        UIBarButtonItem *(^room)(void) = ^{ return [UIBarButtonItem flexibleSpaceItem]; };
        UIBarButtonItem *more = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis"] menu:[UIMenu menuWithChildren:@[
            [UIAction actionWithTitle:@"Select same sender" image:[UIImage systemImageNamed:@"person.2"] identifier:nil
                              handler:^(UIAction *a) { DrainAct(@"sender"); }],
            [UIAction actionWithTitle:@"Select all" image:[UIImage systemImageNamed:@"checklist.checked"] identifier:nil
                              handler:^(UIAction *a) { DrainAct(@"all"); }],
            [UIAction actionWithTitle:@"Clear selection" image:[UIImage systemImageNamed:@"xmark"] identifier:nil
                              handler:^(UIAction *a) { DrainAct(@"clear"); }],
        ]]];
        more.accessibilityLabel = @"more";
        self.screen.toolbarItems = @[
            button(@"archivebox", @"archive", ^{ DrainAct(@"archive"); }), room(),
            button(@"envelope.open", @"read", ^{ DrainAct(@"read"); }), room(),
            button(@"clock", @"later", ^{ DrainAct(@"later"); }), room(), more,
        ];
        if (!picked) self.screen.toolbarItems = nil;
        if (@available(iOS 26.0, *)) if (side) {
            // No bar across the top: everything goes down the column, search and settings at its
            // foot under the thumb.
            if (!picked) {
                self.screen.toolbarItems = @[ item.leftBarButtonItems.firstObject, item.searchBarPlacementBarButtonItem ];
            } else {
                NSMutableArray *column = [NSMutableArray arrayWithArray:item.leftBarButtonItems];
                [column addObjectsFromArray:item.rightBarButtonItems];
                [column addObject:room()];
                [column addObjectsFromArray:self.screen.toolbarItems];
                self.screen.toolbarItems = column;
            }
            item.leftBarButtonItems = item.rightBarButtonItems = nil;
        }
    }

    NSArray<NSString *> *names = state[@"tabs"];
    BOOL counted = side && picked && !searching, tabbed = names.count > 0;
    self.count.hidden = !counted;
    self.count.text = item.title;
    if (picked || searching) names = @[];
    // Hidden while picking or searching, they stay as they were, scrolled where they were.
    if (names.count) [self.tabs show:names selected:[state[@"tab"] integerValue]];
    self.tabs.hidden = !names.count;
    NSString *news = state[@"news"];
    // Hidden, it keeps its words: measured without any it would come back that small, and cut them.
    if (news.length && ![news isEqualToString:self.news.configuration.title]) {
        UIButtonConfiguration *look = self.news.configuration;
        look.title = news;
        [UIView performWithoutAnimation:^{
            self.news.configuration = look;
            [self.news updateConfiguration];
            [self.news invalidateIntrinsicContentSize];
        }];
    }
    self.news.hidden = !news.length;
    CGFloat under = news.length ? 44 : 0;
    self.tabsFoot.constant = -under - 6;
    self.tabsTall.constant = self.tabs.height;
    // The count keeps the tabs' room, so that no row moves when a selection starts or ends.
    CGFloat strip = names.count || (counted && tabbed) ? self.tabs.height + 12 : counted ? 44 : 0;
    UIEdgeInsets room = UIEdgeInsetsMake(under + strip, 0, 0, 0);
    if (!UIEdgeInsetsEqualToEdgeInsets(self.screen.additionalSafeAreaInsets, room)) self.screen.additionalSafeAreaInsets = room;

    if (!searching && self.search.active) self.search.active = NO;
}

- (void)place:(NSDictionary *)state {
    NSString *key = state[@"key"];
    CGFloat tall = [state[@"content"] doubleValue];
    CGSize size = CGSizeMake(self.scroll.bounds.size.width, tall);
    if (self.key && ![self.key isEqualToString:key]) {
        self.places[self.key] = @(self.scroll.contentOffset.y - self.rest);
        self.scroll.contentSize = size;
        // A search starts at its first result, also one made before.
        CGFloat from = [key hasPrefix:@"search:"] ? 0 : [self.places[key] doubleValue];
        self.scroll.contentOffset = CGPointMake(0, self.rest + from);
    } else if (!CGSizeEqualToSize(self.scroll.contentSize, size)) {
        self.scroll.contentSize = size;
    }
    self.key = key;
    [self report];
}

// ---- the screens ----

- (void)show:(NSDictionary *)state {
    self.state = state;
    NSString *screen = state[@"screen"];
    BOOL welcome = [screen isEqualToString:@"welcome"];
    self.scroll.scrollEnabled = !welcome;
    if (self.leaving && ![screen isEqualToString:self.leaving]) self.leaving = nil;

    UIViewController *wanted = nil;
    if (!self.leaving && [screen isEqualToString:@"reader"]) {
        wanted = DrainReaderScreen();
        [DrainReaderScreen() show:state[@"reading"]];
    } else if (!self.leaving && [screen isEqualToString:@"settings"]) {
        if (!self.settings) self.settings = [DrainSettings new];
        wanted = self.settings;
        [self.settings show:state[@"groups"]];
    }
    UIViewController *top = self.nav.topViewController;
    if (wanted && top != wanted) [self.nav setViewControllers:@[ self.screen, wanted ] animated:YES];
    else if (!wanted && !self.leaving && top != self.screen) [self.nav popToRootViewControllerAnimated:YES];

    [self welcomed:state];
    [self bars:state];
    if (!welcome) [self place:state];
    else {
        self.scroll.contentSize = CGSizeZero;
        [self report];
    }
    [self tools:self.nav.topViewController animated:YES];
    [self toast:state[@"toast"] undo:[state[@"undo"] boolValue]];
}

/// The bars that `top` shows.
- (void)tools:(UIViewController *)top animated:(BOOL)animated {
    BOOL welcome = [self.state[@"screen"] isEqualToString:@"welcome"];
    BOOL list = top == self.screen, picked = [self.state[@"selected"] integerValue] > 0;
    BOOL bare = welcome || (self.side && list);
    if (self.nav.navigationBarHidden != bare) [self.nav setNavigationBarHidden:bare animated:NO];
    BOOL wanted = [top isKindOfClass:DrainReader.class] || (list && !welcome && (picked || self.side));
    if (self.nav.toolbarHidden == wanted) [self.nav setToolbarHidden:!wanted animated:animated];
}

- (void)navigationController:(UINavigationController *)nav willShowViewController:(UIViewController *)next animated:(BOOL)animated {
    if (next == self.screen) [self tools:next animated:animated];
}

// Going back is UIKit's, with the button or the swipe; Blood hears once it has happened.
- (void)navigationController:(UINavigationController *)nav didShowViewController:(UIViewController *)shown animated:(BOOL)animated {
    NSString *screen = self.state[@"screen"];
    if (shown == self.screen && ([screen isEqualToString:@"reader"] || [screen isEqualToString:@"settings"])) {
        self.leaving = screen;
        DrainAct([screen isEqualToString:@"reader"] ? @"close" : @"help_close");
    }
    [self tools:self.nav.topViewController animated:YES];
    [self placeToast];
}

@end

UIViewController *DrainChrome(UIViewController *screen) {
    list = [[DrainList alloc] initWithScreen:screen];
    return list.nav;
}
void DrainHost(UIView *surface) { [list host:surface]; }
void DrainShow(NSDictionary *state) { [list show:state]; }
void DrainScrollBy(double points) { [list scrollBy:points]; }
