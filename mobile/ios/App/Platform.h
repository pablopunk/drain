// The app's native side: what `main.blood`'s `Native` service and `loop.blood`'s `OUT_` codes ask.
#import <UIKit/UIKit.h>

/// Connects to the screen's view controller, which holds Blood's surface.
void DrainAttach(UIViewController *screen);

/// A URL the app was opened with: the sign-in redirect, when one is awaited.
void DrainOpenURL(NSURL *url);

/// What a code in front of the camera says (`Scanner.m`).
void DrainScanned(NSString *text);
