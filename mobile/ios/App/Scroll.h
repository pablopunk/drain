// The list's scrolling is UIKit's own: an ordinary scroll view, holding Blood's surface still while
// its offset says where the rows go. Momentum, bouncing, catching, the indicator, the status bar's
// tap and pull to refresh are all the system's.
#import <UIKit/UIKit.h>

@interface DrainScroll : UIScrollView
@property(nonatomic, weak) UIView *surface;
@end
