// The app's native side: what `main.blood`'s `Native` service and `loop.blood`'s `OUT_` codes ask.
#import <UIKit/UIKit.h>

/// Connects to the screen's view controller, which holds Blood's surface.
void DrainAttach(UIViewController *screen);

/// A URL the app was opened with: the sign-in redirect, when one is awaited.
void DrainOpenURL(NSURL *url);

/// What a code in front of the camera says (`Scanner.m`).
void DrainScanned(NSString *text);

void DrainTell(uint32_t kind, NSString *text);
/// NO when the screen's surface can't take it now.
BOOL DrainSendNow(uint32_t kind, NSString *text);
BOOL DrainHasScreen(void);
/// Changes made on the screen are still on their way to Gmail.
BOOL DrainStillSending(void);
/// HTTPS requests made since the launch.
NSUInteger DrainRequests(void);
void DrainLog(NSString *line);
