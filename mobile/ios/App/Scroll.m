#import "Scroll.h"

@implementation DrainScroll

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.alwaysBounceVertical = YES;
    // Blood times long presses and swipes itself, from the moment the finger lands.
    self.delaysContentTouches = NO;
    self.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.accessibilityIdentifier = @"list";
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    // The surface stays where the screen is, behind the indicator and the refresh control.
    self.surface.frame = self.bounds;
}

/// A touch on a moving list stops it, and does nothing to the row under it.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit && self.decelerating ? self : hit;
}

/// A drag that starts sideways is a row's swipe, which may then go up and down to take more.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    if (gesture == self.panGestureRecognizer && !self.decelerating) {
        CGPoint moved = [self.panGestureRecognizer translationInView:self];
        if (CGPointEqualToPoint(moved, CGPointZero)) moved = [self.panGestureRecognizer velocityInView:self];
        if (fabs(moved.x) > fabs(moved.y)) return NO;
    }
    return [super gestureRecognizerShouldBegin:gesture];
}

@end
