#import <UIKit/UIKit.h>
#import "BloodViewController.h"
#import "Platform.h"
#import "Chrome.h"
#import "Testing.h"
#import "Background.h"

@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>
@property(nonatomic) UIWindow *window;
@end
@implementation SceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
#if TARGET_OS_SIMULATOR
    if (DrainTestDelaysScreen(^{ [self open:scene]; })) return;
#endif
    [self open:scene];
}
- (void)open:(UIScene *)scene {
    DrainBackgroundStopHeadless();
    NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    BloodViewController *screen = [[BloodViewController alloc] initWithSnapshotURL:[caches URLByAppendingPathComponent:@"snapshot"]];
    screen.view.backgroundColor = UIColor.systemBackgroundColor;
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = DrainChrome(screen);
    DrainAttach(screen);
    [self.window makeKeyAndVisible];
}
- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)contexts {
    for (UIOpenURLContext *context in contexts) DrainOpenURL(context.URL);
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    DrainBackgroundRegister();
#if TARGET_OS_SIMULATOR
    DrainTestTriggers();
#endif
    return YES;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
#if TARGET_OS_SIMULATOR
        DrainTestWipe();
        DrainTestProbe();
#endif
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class));
    }
}
