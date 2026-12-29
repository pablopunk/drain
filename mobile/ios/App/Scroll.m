#import "Scroll.h"
#import <UIKit/UIGestureRecognizerSubclass.h>

static int way;

int drain_ios_way(void) { return way; }

/// Says once, for each touch, whether it swipes a row or scrolls the list, from where the finger
/// is when it has gone a little. The scroll view's pan waits for it and, when it says swipe, can't
/// begin until the finger lifts; Blood's surface takes the same answer (`patch_host.py`).
@interface DrainGate : UIGestureRecognizer
@property(nonatomic, weak) UITouch *finger;
@property(nonatomic) CGPoint from;
@end

@implementation DrainGate

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.finger) {
        for (UITouch *touch in touches) [self ignoreTouch:touch forEvent:event];
        return;
    }
    self.finger = touches.anyObject;
    self.from = [self.finger locationInView:nil];
    way = 0;
    // A touch on a moving list is for the list.
    if (((UIScrollView *)self.view).decelerating) [self scrolls];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!self.finger || ![touches containsObject:self.finger]) return;
    if (self.state != UIGestureRecognizerStatePossible) {
        self.state = UIGestureRecognizerStateChanged;
        return;
    }
    CGPoint at = [self.finger locationInView:nil];
    CGFloat dx = at.x - self.from.x, dy = at.y - self.from.y;
    if (hypot(dx, dy) < 10) return;
    // Nearer level than upright: thumbs don't swipe straight.
    if (fabs(dx) > fabs(dy)) {
        way = 1;
        self.state = UIGestureRecognizerStateBegan;
    } else {
        [self scrolls];
    }
}

- (void)scrolls {
    way = 2;
    self.state = UIGestureRecognizerStateFailed;
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self lifted:touches]; }
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self lifted:touches]; }

- (void)lifted:(NSSet<UITouch *> *)touches {
    if (!self.finger || ![touches containsObject:self.finger]) return;
    self.state = self.state == UIGestureRecognizerStatePossible ? UIGestureRecognizerStateFailed : UIGestureRecognizerStateEnded;
}

- (void)reset {
    [super reset];
    self.finger = nil;
}

// The list's own scrolling is all it holds back.
- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)other { return other == ((UIScrollView *)self.view).panGestureRecognizer; }
- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)other { return NO; }

@end

@implementation DrainScroll

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.alwaysBounceVertical = YES;
    // Blood times long presses and swipes itself, from the moment the finger lands.
    self.delaysContentTouches = NO;
    self.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.accessibilityIdentifier = @"list";
    DrainGate *gate = [DrainGate new];
    gate.cancelsTouchesInView = NO;
    gate.delaysTouchesEnded = NO;
    [self addGestureRecognizer:gate];
    [self.panGestureRecognizer requireGestureRecognizerToFail:gate];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    // A list that changed width, on folding or turning, has nothing to scroll sideways.
    CGSize all = self.contentSize;
    if (all.width && all.width != self.bounds.size.width) self.contentSize = CGSizeMake(self.bounds.size.width, all.height);
    // The surface stays where the screen is, behind the indicator and the refresh control.
    self.surface.frame = self.bounds;
}

/// A touch on a moving list stops it, and does nothing to the row under it.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit && self.decelerating ? self : hit;
}

@end
