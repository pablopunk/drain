// The symbols on the strips swiped rows uncover, and how many rows go with them. Blood draws the
// colour and says where each strip is; these lie on its surface.
#import "Chrome.h"

/// How far in from the screen's edge the symbol's middle sits, and the count's beyond it.
static const CGFloat Edge = 36, Next = 34;

@interface DrainStrip : UIView
@property(nonatomic) UIImageView *symbol;
@property(nonatomic) UILabel *count;
@property(nonatomic) NSString *name;
@end

@implementation DrainStrip

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.clipsToBounds = YES;
    _symbol = [UIImageView new];
    _symbol.tintColor = UIColor.whiteColor;
    _count = [UILabel new];
    _count.textColor = UIColor.blackColor;
    _count.backgroundColor = UIColor.whiteColor;
    _count.textAlignment = NSTextAlignmentCenter;
    _count.clipsToBounds = YES;
    [self addSubview:_symbol];
    [self addSubview:_count];
    return self;
}

@end

void DrainStrips(UIView *surface, NSString *strips) {
    static NSMutableArray<DrainStrip *> *pool;
    static BOOL was;
    if (!pool) pool = [NSMutableArray array];
    CGFloat scale = MIN(1.35, MAX(0.9, [UIFontMetrics.defaultMetrics scaledValueForValue:17] / 17));
    NSUInteger used = 0;
    BOOL armed = NO;
    for (NSString *line in [strips componentsSeparatedByString:@"\n"]) {
        NSArray<NSString *> *f = [line componentsSeparatedByString:@" "];
        if (f.count < 6) continue;
        if (used == pool.count) [pool addObject:[DrainStrip new]];
        DrainStrip *strip = pool[used++];
        if (strip.superview != surface) [surface addSubview:strip];
        CGFloat off = f[2].doubleValue, wide = fabs(off), tall = f[1].doubleValue;
        BOOL left = off < 0;
        armed = f[3].boolValue;
        strip.hidden = NO;
        strip.frame = CGRectMake(left ? surface.bounds.size.width - wide : 0, f[0].doubleValue, wide, tall);
        if (![strip.name isEqualToString:f[5]]) {
            strip.name = f[5];
            strip.symbol.image = [UIImage systemImageNamed:f[5] withConfiguration:
                [UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightSemibold]];
        }
        CGSize size = strip.symbol.image.size;
        strip.symbol.bounds = CGRectMake(0, 0, size.width * scale, size.height * scale);
        strip.symbol.center = CGPointMake(left ? wide - Edge : Edge, tall / 2);
        // It comes as the strip opens wide enough to hold it.
        strip.symbol.alpha = MIN(1, MAX(0, (wide - 16) / 40));
        NSInteger n = f[4].integerValue;
        strip.count.hidden = !n || wide < Edge + Next + 16;
        if (!strip.count.hidden) {
            strip.count.text = [NSString stringWithFormat:@"%ld", (long)n];
            strip.count.font = [UIFont monospacedDigitSystemFontOfSize:13 * scale weight:UIFontWeightBold];
            CGFloat h = 22 * scale, w = MAX(h, strip.count.intrinsicContentSize.width + 12);
            strip.count.layer.cornerRadius = h / 2;
            strip.count.bounds = CGRectMake(0, 0, w, h);
            CGFloat x = Edge + Next * scale;
            strip.count.center = CGPointMake(left ? wide - x : x, tall / 2);
        }
    }
    for (NSUInteger i = used; i < pool.count; i++) pool[i].hidden = YES;
    // Letting go would act: the symbols pop.
    if (armed && !was && !UIAccessibilityIsReduceMotionEnabled()) {
        for (NSUInteger i = 0; i < used; i++) {
            UIView *symbol = pool[i].symbol;
            symbol.transform = CGAffineTransformMakeScale(1.45, 1.45);
            [UIView animateWithDuration:0.4 delay:0 usingSpringWithDamping:0.5 initialSpringVelocity:0
                                options:UIViewAnimationOptionAllowUserInteraction
                             animations:^{ symbol.transform = CGAffineTransformIdentity; } completion:nil];
        }
    }
    was = armed;
}
