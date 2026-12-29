// Stand-ins for the tests, in the simulator only.
#import <Foundation/Foundation.h>

#if TARGET_OS_SIMULATOR
/// With `--wipe`, forgets every sign-in and file, so a test starts from nothing.
void DrainTestWipe(void);
/// With DRAIN_NET_STUB=FILE, every request is answered here instead of by Google, and the client
/// id of each token request is added to FILE.
void DrainTestNet(NSURLSessionConfiguration *configuration);
/// With DRAIN_PROBE=FILE, a line per screen frame is written there: the time, how far the list and
/// the open mail are scrolled, and how long the main thread worked since the last one.
void DrainTestProbe(void);
#endif
