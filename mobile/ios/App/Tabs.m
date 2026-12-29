// The category tabs: they share the width while their names and counts fit, and scroll sideways
// once they don't, the next one showing at the edge.
#import "Tabs.h"
#import "Chrome.h"

/// The gap to the screen's sides, and the track's inside its buttons.
static const CGFloat Side = 16, Rim = 2, Least = 72;
/// The tabs before the categories', and how near the bar's end a held tab scrolls it.
static const NSInteger Pinned = 2;
static const CGFloat Edge = 56;

@interface DrainTabs ()
@property(nonatomic) UIView *track, *thumb;
@property(nonatomic) NSMutableArray<UIButton *> *buttons;
@property(nonatomic) NSArray<NSString *> *names;
@property(nonatomic) NSInteger selected;
/// The selected tab has to be brought into view: it, or how many there are, changed.
@property(nonatomic) BOOL follow, moved;
@property(nonatomic) CGFloat laid;
/// The tab being held: its place, and the place it would be dropped at.
@property(nonatomic) UIButton *held;
@property(nonatomic) NSInteger from, to;
/// The finger, from the bar's left edge, and how far right of it the tab's middle is.
@property(nonatomic) CGFloat finger, grip;
@property(nonatomic) CADisplayLink *edges;
/// What Blood showed while a tab was held.
@property(nonatomic) NSArray<NSString *> *later;
@property(nonatomic) NSInteger laterSelected;
@property(nonatomic) UIImpactFeedbackGenerator *lift;
@property(nonatomic) UISelectionFeedbackGenerator *step;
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
    // A finger that moves before the press is long enough scrolls the bar, as before.
    UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(press:)];
    press.minimumPressDuration = 0.35;
    [self addGestureRecognizer:press];
    _lift = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    _step = [UISelectionFeedbackGenerator new];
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
    button.tag = i;
    button.accessibilityCustomActions = (NSInteger)i < Pinned ? nil : @[ [self action:@"Move up" for:i by:-1], [self action:@"Move down" for:i by:1] ];
}

- (UIAccessibilityCustomAction *)action:(NSString *)name for:(NSInteger)i by:(NSInteger)step {
    __weak DrainTabs *me = self;
    return [[UIAccessibilityCustomAction alloc] initWithName:name actionHandler:^BOOL(UIAccessibilityCustomAction *a) {
        NSInteger to = i + step;
        if (to < Pinned || to >= (NSInteger)me.buttons.count) return NO;
        [me drop:i at:to];
        return YES;
    }];
}

/// The tabs as they are once the one at `from` is at `to`, shown at once so that nothing jumps
/// while Blood hears of it.
- (void)drop:(NSInteger)from at:(NSInteger)to {
    NSMutableArray *names = [self.names mutableCopy];
    UIButton *button = self.buttons[from];
    NSString *name = names[from];
    [self.buttons removeObjectAtIndex:from];
    [self.buttons insertObject:button atIndex:to];
    [names removeObjectAtIndex:from];
    [names insertObject:name atIndex:to];
    self.names = names;
    if (self.selected == from) self.selected = to;
    else if (from < self.selected && self.selected <= to) self.selected--;
    else if (to <= self.selected && self.selected < from) self.selected++;
    for (NSUInteger i = 0; i < self.buttons.count; i++) [self dress:i];
    [self setNeedsLayout];
    if (self.reordered) self.reordered(from, to);
}

- (void)press:(UILongPressGestureRecognizer *)press {
    CGPoint at = [press locationInView:self];
    self.finger = at.x - self.contentOffset.x;
    switch (press.state) {
        case UIGestureRecognizerStateBegan: {
            for (NSInteger i = Pinned; i < (NSInteger)self.buttons.count; i++)
                if (CGRectContainsPoint(self.buttons[i].frame, at)) self.held = self.buttons[i];
            if (!self.held) return;
            self.from = self.to = self.held.tag;
            self.grip = self.held.center.x - at.x;
            self.scrollEnabled = NO;
            self.held.highlighted = NO;
            // The held tab is a pill of its own over the rest; the selected one has the thumb.
            if (self.from != self.selected) self.held.backgroundColor = self.thumb.backgroundColor;
            self.held.layer.cornerRadius = self.held.bounds.size.height / 2;
            // Over the rest only along with its own tab: it would hide the selected one's name.
            if (self.from == self.selected) [self bringSubviewToFront:self.thumb];
            [self bringSubviewToFront:self.held];
            [self.lift impactOccurred];
            [self settle:^{ self.held.transform = CGAffineTransformMakeScale(1.08, 1.08); }];
            self.edges = [CADisplayLink displayLinkWithTarget:self selector:@selector(edge:)];
            [self.edges addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
            break;
        }
        case UIGestureRecognizerStateChanged:
            if (self.held) [self carry];
            break;
        case UIGestureRecognizerStateEnded:
            if (self.held) [self release:YES];
            break;
        default:
            if (self.held) [self release:NO];
    }
}

/// The held tab under the finger, and the others out of its way.
- (void)carry {
    CGFloat half = self.held.bounds.size.width / 2;
    CGFloat x = self.contentOffset.x + self.finger + self.grip;
    x = MAX(CGRectGetMaxX(self.buttons[Pinned - 1].frame) + half, x);
    x = MIN(self.contentSize.width - Side - Rim - half, x);
    self.held.center = CGPointMake(x, self.held.center.y);
    if (self.from == self.selected) self.thumb.center = self.held.center;
    NSArray<UIButton *> *order = [self order];
    NSInteger to = self.to;
    // A place is taken once the tab's edge passes its middle: a wide tab's middle never gets past
    // a narrow one's at an end.
    if (to + 1 < (NSInteger)order.count && x + half > order[to + 1].center.x) to++;
    else if (to > Pinned && x - half < order[to - 1].center.x) to--;
    if (to == self.to) return;
    self.to = to;
    [self.step selectionChanged];
    [self setNeedsLayout];
    [self settle:^{ [self layoutIfNeeded]; }];
}

- (void)edge:(CADisplayLink *)link {
    CGFloat width = self.bounds.size.width, end = MAX(0, self.contentSize.width - width);
    CGFloat speed = self.finger < Edge ? self.finger - Edge : MAX(0, self.finger - (width - Edge));
    CGFloat at = MAX(0, MIN(end, self.contentOffset.x + speed * (link.targetTimestamp - link.timestamp) * 8));
    if (at == self.contentOffset.x) return;
    self.contentOffset = CGPointMake(at, 0);
    [self carry];
}

- (NSArray<UIButton *> *)order {
    if (!self.held) return self.buttons;
    NSMutableArray<UIButton *> *order = [self.buttons mutableCopy];
    [order removeObject:self.held];
    [order insertObject:self.held atIndex:self.to];
    return order;
}

- (void)release:(BOOL)dropped {
    UIButton *button = self.held;
    NSInteger from = self.from, to = dropped ? self.to : self.from;
    [self.edges invalidate];
    self.edges = nil;
    self.held = nil;
    self.scrollEnabled = YES;
    button.backgroundColor = nil;
    [self insertSubview:self.thumb aboveSubview:self.track];
    if (to != from) {
        self.later = nil;
        [self drop:from at:to];
    } else if (self.later) {
        [self show:self.later selected:self.laterSelected];
        self.later = nil;
    }
    [self.lift impactOccurred];
    [self setNeedsLayout];
    [self settle:^{
        button.transform = CGAffineTransformIdentity;
        [self layoutIfNeeded];
    }];
}

- (void)settle:(void (^)(void))change {
    if (UIAccessibilityIsReduceMotionEnabled()) change();
    else [UIView animateWithDuration:0.2 delay:0
                             options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                          animations:change completion:nil];
}

- (void)show:(NSArray<NSString *> *)names selected:(NSInteger)selected {
    if (self.held) {
        self.later = names;
        self.laterSelected = selected;
        return;
    }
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
    for (UIButton *button in [self order]) {
        NSInteger i = [self.buttons indexOfObjectIdenticalTo:button];
        CGRect frame = CGRectMake(x, Rim, wide[i].doubleValue, height - 2 * Rim);
        // The held tab is where the finger has it.
        if (button == self.held) {
            if (i == self.selected) on = CGRectMake(button.center.x - frame.size.width / 2, Rim, frame.size.width, frame.size.height);
        } else {
            // Not `frame`, which a tab still shrinking back from being held can't take.
            button.bounds = CGRectMake(0, 0, frame.size.width, frame.size.height);
            button.center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
            if (i == self.selected) on = frame;
        }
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
    if (self.follow && !self.tracking && !self.held) {
        // The selected tab whole, with a part of its neighbours.
        CGFloat part = Side + 32;
        at = MIN(at, on.origin.x - part);
        at = MAX(at, CGRectGetMaxX(on) + part - self.bounds.size.width);
        at = MAX(0, MIN(end, at));
        if (at != self.contentOffset.x) [self setContentOffset:CGPointMake(at, 0) animated:!first && !still];
        self.follow = NO;
    } else if (at > end && !self.tracking && !self.decelerating && !self.held) {
        self.contentOffset = CGPointMake(end, 0);
    }
}

@end
