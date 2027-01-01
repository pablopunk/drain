// Mail fetched while drain is not on screen: the refresh iOS grants now and then, and the moment
// after leaving, while changes are still on their way.
#import <UIKit/UIKit.h>

/// Before the app has finished launching.
void DrainBackgroundRegister(void);
/// A screen is about to open Blood: never two at once, as both write the same outbox and cache.
void DrainBackgroundStopHeadless(void);
/// Blood said what was asked for is over.
void DrainBackgroundIdle(BOOL failed);
/// A request was answered.
void DrainBackgroundWake(void);
/// YES when the message is the headless host's, which has no screen to act on it.
BOOL DrainBackgroundTakes(int32_t code, NSString *data);
/// One run of the refresh, as iOS starts it; `done` is called once.
void DrainBackgroundRun(void (^done)(BOOL success));
/// iOS wants the run over now.
void DrainBackgroundExpire(void);
