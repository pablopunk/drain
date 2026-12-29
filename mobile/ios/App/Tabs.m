// The category tabs: they share the width while their names and counts fit, and scroll sideways
// once they don't, the next one showing at the edge.
#import "Tabs.h"
#import "Chrome.h"

/// The gap to the screen's sides, and the track's inside its buttons.
static const CGFloat Side = 16, Rim = 2, Least = 72;

@interface DrainTabs ()
@property(nonatomic) UIView *track, *thumb;
@property(nonatomic) NSMutableArray<UIButton *> *buttons;
@property(nonatomic) NSArray<NSString *> *names;
@property(nonatomic) NSInteger selected;
/// The selected tab has to be brought into view: it, or how many there are, changed.
@property(nonatomic) BOOL follow, moved;
@property(nonatomic) CGFloat laid;
@end

@implementation DrainTabs

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.showsHorizontalScrollIndicator = NO;
    self.showsVerticalScrollIndicator = NO;
    // The status bar's tap is the list's.
    self.scrollsToTop = NO;
    self.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    _track = [UIView new];
    _track.backgroundColor = UIColor.tertiarySystemFillColor;
    _thumb = [UIView new];
    _thumb.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        return t.userInterfaceStyle == UIUserInterfaceStyleLight ? UIColor.whiteColor : [UIColor colorWithWhite:0.36 alpha:1];
    }];
    _thumb.layer.shadowOpacity = 0.12;
    _thumb.layer.shadowRadius = 4;
    _thumb.layer.shadowOffset = CGSizeMake(0, 1);
    [self addSubview:_track];
    [self addSubview:_thumb];
    _buttons = [NSMutableArray array];
    [self registerForTraitChanges:@[ UITraitPreferredContentSizeCategory.class ]
                       withTarget:self action:@selector(resized)];
    return self;
}

- (UIFont *)font:(BOOL)selected {
    UIFont *font = [UIFont systemFontOfSize:15 weight:selected ? UIFontWeightSemibold : UIFontWeightMedium];
    return [[UIFontMetrics metricsForTextStyle:UIFontTextStyleSubheadline]
        scaledFontForFont:font maximumPointSize:28 compatibleWithTraitCollection:self.traitCollection];
}

- (CGFloat)height { return MAX(36, ceil([self font:YES].lineHeight) + 16); }

- (void)resized {
    for (NSUInteger i = 0; i < self.buttons.count; i++) [self dress:i];
    self.follow = YES;
    [self setNeedsLayout];
    if (self.grew) self.grew();
}

- (void)dress:(NSUInteger)i {
    UIButton *button = self.buttons[i];
    BOOL on = (NSInteger)i == self.selected;
    button.titleLabel.font = [self font:on];
    [button setTitle:self.names[i] forState:UIControlStateNormal];
    button.accessibilityTraits = UIAccessibilityTraitButton | (on ? UIAccessibilityTraitSelected : 0);
}

- (void)show:(NSArray<NSString *> *)names selected:(NSInteger)selected {
    if ([names isEqualToArray:self.names] && selected == self.selected) return;
    BOOL other = selected != self.selected || names.count != self.names.count;
    self.moved = selected != self.selected && names.count == self.names.count;
    while (self.buttons.count > names.count) {
        [self.buttons.lastObject removeFromSuperview];
        [self.buttons removeLastObject];
    }
    while (self.buttons.count < names.count) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        [button setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
        [button setTitleColor:UIColor.secondaryLabelColor forState:UIControlStateHighlighted];
        button.tag = self.buttons.count;
        [button addTarget:self action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:button];
        [self.buttons addObject:button];
    }
    self.names = names;
    self.selected = selected;
    for (NSUInteger i = 0; i < names.count; i++) [self dress:i];
    if (other) self.follow = YES;
    [self setNeedsLayout];
}

- (void)tapped:(UIButton *)button { if (self.picked) self.picked(button.tag); }

// A drag that starts on a tab scrolls the bar.
- (BOOL)touchesShouldCancelInContentView:(UIView *)view { return YES; }

/// Each tab's width: what its text needs, then a share of what is left over, or, when they don't
/// all fit, a little more on the first ones so that the one at the screen's edge is seen in part.
- (NSArray<NSNumber *> *)widths {
    NSUInteger n = self.names.count;
    CGFloat room = self.bounds.size.width - 2 * (Side + Rim), sum = 0, most = 0;
    NSMutableArray<NSNumber *> *wide = [NSMutableArray array];
    for (NSString *name in self.names) {
        CGFloat w = MAX(Least, ceil([name sizeWithAttributes:@{NSFontAttributeName : [self font:YES]}].width) + 24);
        [wide addObject:@(w)];
        sum += w;
        most = MAX(most, w);
    }
    if (!n) return wide;
    if (sum <= room) {
        for (NSUInteger i = 0; i < n; i++)
            wide[i] = @(most * n <= room ? room / n : wide[i].doubleValue + (room - sum) / n);
        return wide;
    }
    CGFloat edge = self.bounds.size.width, start = Side + Rim;
    NSUInteger k = 0;
    while (k < n && start + wide[k].doubleValue <= edge) start += wide[k++].doubleValue;
    if (k >= n) return wide;
    CGFloat shown = edge - start, w = wide[k].doubleValue;
    if (shown >= 28 && shown <= w - 16) return wide;
    if (shown < 28 && k > 1) {
        k -= 1;
        start -= wide[k].doubleValue;
        w = wide[k].doubleValue;
        shown = edge - start;
    }
    CGFloat more = shown - w / 2;
    if (k > 0 && more > 0)
        for (NSUInteger i = 0; i < k; i++) wide[i] = @(wide[i].doubleValue + more / k);
    return wide;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (!self.names.count || !self.bounds.size.width) return;
    if (self.bounds.size.width != self.laid) self.follow = YES;
    BOOL first = !self.laid;
    self.laid = self.bounds.size.width;
    CGFloat height = self.bounds.size.height, x = Side + Rim;
    NSArray<NSNumber *> *wide = [self widths];
    CGRect on = CGRectZero;
    for (NSUInteger i = 0; i < self.buttons.count; i++) {
        CGRect frame = CGRectMake(x, Rim, wide[i].doubleValue, height - 2 * Rim);
        self.buttons[i].frame = frame;
        if ((NSInteger)i == self.selected) on = frame;
        x += frame.size.width;
    }
    self.track.frame = CGRectMake(Side, 0, x + Rim - Side, height);
    self.track.layer.cornerRadius = height / 2;
    CGSize size = CGSizeMake(x + Rim + Side, height);
    if (!CGSizeEqualToSize(self.contentSize, size)) self.contentSize = size;
    BOOL still = UIAccessibilityIsReduceMotionEnabled();
    void (^place)(void) = ^{
        self.thumb.frame = on;
        self.thumb.layer.cornerRadius = on.size.height / 2;
    };
    if (self.moved && !still)
        [UIView animateWithDuration:0.3 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0
                            options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                         animations:place completion:nil];
    else place();
    self.moved = NO;

    CGFloat end = MAX(0, size.width - self.bounds.size.width), at = self.contentOffset.x;
    if (self.follow && !self.tracking) {
        // The selected tab whole, with a part of its neighbours.
        CGFloat part = Side + 32;
        at = MIN(at, on.origin.x - part);
        at = MAX(at, CGRectGetMaxX(on) + part - self.bounds.size.width);
        at = MAX(0, MIN(end, at));
        if (at != self.contentOffset.x) [self setContentOffset:CGPointMake(at, 0) animated:!first && !still];
        self.follow = NO;
    } else if (at > end && !self.tracking && !self.decelerating) {
        self.contentOffset = CGPointMake(end, 0);
    }
}

@end
