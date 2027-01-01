// Stand-ins for the tests, in the simulator only.
#import <Foundation/Foundation.h>

#if TARGET_OS_SIMULATOR
/// With `--wipe`, forgets every sign-in and file, so a test starts from nothing.
void DrainTestWipe(void);
/// With DRAIN_NET_STUB=FILE, every request is answered here instead of by Google, and the client
/// id of each token request is added to FILE.
void DrainTestNet(NSURLSessionConfiguration *configuration);
/// With DRAIN_PROBE=FILE, a line per screen frame is written there: the time, how far the list and
/// the open mail are scrolled, how long the main thread worked since the last one, how far the
/// list is from resting at its top and whether it is being refreshed.
void DrainTestProbe(void);
/// With DRAIN_LOG=FILE, drain's log goes there too.
void DrainTestLog(NSString *line);
/// While the file DRAIN_KEYCHAIN_LOCKED names exists, the Keychain is locked.
BOOL DrainTestLocked(void);
/// With DRAIN_SCENE_DELAY=SECONDS the screen comes up that late, and a refresh starts without it,
/// as in a launch iOS makes in the background.
BOOL DrainTestDelaysScreen(void (^open)(void));
/// The notifications `com.pablopunk.drain.test.sync` and `.expire` start a refresh and end it, as
/// the simulator schedules none.
void DrainTestTriggers(void);
#endif
/// `usual`, or DRAIN_RUN_LIMIT's seconds in the simulator.
NSTimeInterval DrainRunLimit(NSTimeInterval usual);
#if TARGET_OS_SIMULATOR
#endif
