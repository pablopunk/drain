// What UIKit draws around Blood's list, and what those files share.
#import <UIKit/UIKit.h>

@class WKWebView;

/// `loop.blood`'s events for the list's place and a control's use.
enum { DrainInScroll = 1010, DrainInAction = 1011 };

// From `Platform.m`: an event for Blood, queued, or sent at once.
void DrainTell(uint32_t kind, NSString *text);
BOOL DrainSendNow(uint32_t kind, NSString *text);
void DrainTick(void);
void DrainLog(NSString *line);

/// The navigation around Blood's screen, which becomes the window's root.
UIViewController *DrainChrome(UIViewController *screen);
/// Puts Blood's surface inside the list's scroll view.
void DrainHost(UIView *surface);
/// What Blood says the bars and screens show (`chrome.blood`).
void DrainShow(NSDictionary *state);
void DrainScrollBy(double points);
/// What lies on the swiped rows' strips, on Blood's surface.
void DrainStrips(UIView *surface, NSString *strips);
void DrainHaptic(NSString *kind);
/// A control was used.
void DrainAct(NSString *name);
void DrainActOn(NSString *name, NSString *argument);
UIColor *DrainAccent(void);
/// What was tapped, which the menu that asks about it points at.
void DrainTapped(UIView *view, CGRect at);

/// The open mail's screen. Its body is where the web view goes.
@interface DrainReader : UIViewController
@property(nonatomic, readonly) UIView *body;
/// Takes the mail's header into the page's scroll view, and gives it up before the page goes.
- (void)adopt:(WKWebView *)page;
- (void)reclaim;
- (void)show:(NSDictionary *)mail;
@end
DrainReader *DrainReaderScreen(void);

@interface DrainSettings : UITableViewController
- (void)show:(NSArray<NSDictionary *> *)groups;
@end

/// A form in a sheet. `done` gets the fields' texts.
void DrainPrompt(NSDictionary *ask, UIViewController *from, void (^done)(NSArray<NSString *> *));
