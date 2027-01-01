#import "Background.h"
#import "Keychain.h"
#import "Platform.h"
#import "Testing.h"
#import "BloodApp.h"
#import <BackgroundTasks/BackgroundTasks.h>
#import <QuartzCore/QuartzCore.h>

static NSString *const Identifier = @"com.pablopunk.drain.sync";
static const NSTimeInterval Earliest = 15 * 60, Longest = 25;
// `loop.blood`'s codes.
enum { OutLog = 0, OutIdle = 18, InWake = 1012, InBackground = 1014, InSync = 1016 };

/// Set while a refresh runs.
static void (^finished)(BOOL);
static NSUInteger run, requestsBefore;
static double startedAt;
static uint64_t startedCpu;
static BOOL askPending;
/// Blood without a screen, and the events it is inside of.
static uint64_t host;
static BOOL inHost, hostIdle, hostFailed;
/// Held after leaving while changes are still being sent.
static UIBackgroundTaskIdentifier sending;
static NSTimer *pump;

static void finish(BOOL success, NSString *why);
static void turn(void);

// ---- Blood without a screen ----

static void hostEvent(uint32_t kind) {
    if (!host || inHost) return;
    inHost = YES;
    blood_ios_event(host, kind, 0, 0, 0, (uint64_t)(CACurrentMediaTime() * 1e9), false, "", 0);
    inHost = NO;
    if (blood_last_trap_code()) { finish(NO, [NSString stringWithFormat:@"trap %s", blood_last_trap_msg()]); return; }
    if (hostIdle) finish(!hostFailed, hostFailed ? @"failed" : @"done");
}

BOOL DrainBackgroundTakes(int32_t code, NSString *data) {
    if (!inHost) return NO;
    if (code == OutLog) DrainLog(data);
    else if (code == OutIdle) { hostIdle = YES; hostFailed = data.length > 0; }
    return YES;
}

static void closeHost(void) {
    if (!host) return;
    blood_ios_close(host);
    host = 0;
}

// ---- the pump ----

/// Only while something is waited for; a finished request turns it at once.
static void pumpIfBusy(void) {
    BOOL busy = finished || sending != UIBackgroundTaskInvalid;
    if (busy && !pump) pump = [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *t) { turn(); }];
    if (!busy) { [pump invalidate]; pump = nil; }
}

static void endSending(NSString *why) {
    if (sending == UIBackgroundTaskInvalid) return;
    DrainLog([@"leaving: " stringByAppendingString:why]);
    UIBackgroundTaskIdentifier held = sending;
    sending = UIBackgroundTaskInvalid;
    pumpIfBusy();
    [UIApplication.sharedApplication endBackgroundTask:held];
}

static void turn(void) {
    if (host) {
        hostEvent(InWake);
    } else if (askPending) {
        askPending = !DrainSendNow(InSync, @"");
    } else if (finished || sending != UIBackgroundTaskInvalid) {
        DrainSendNow(InWake, @"");
    }
    if (sending != UIBackgroundTaskInvalid && !DrainStillSending()) endSending(@"all sent");
}

void DrainBackgroundWake(void) {
    if (finished || sending != UIBackgroundTaskInvalid) dispatch_async(dispatch_get_main_queue(), ^{ turn(); });
}

// ---- a run ----

static void schedule(void) {
    if (DrainKeychainState() == DrainSignedOut) {
        [BGTaskScheduler.sharedScheduler cancelTaskRequestWithIdentifier:Identifier];
        return;
    }
    BGAppRefreshTaskRequest *request = [[BGAppRefreshTaskRequest alloc] initWithIdentifier:Identifier];
    request.earliestBeginDate = [NSDate dateWithTimeIntervalSinceNow:Earliest];
    NSError *error = nil;
    if (![BGTaskScheduler.sharedScheduler submitTaskRequest:request error:&error])
        DrainLog([NSString stringWithFormat:@"refresh not scheduled: %ld", (long)error.code]);
}

static void finish(BOOL success, NSString *why) {
    if (!finished) return;
    DrainLog([NSString stringWithFormat:@"sync run: %@, %.0f ms, cpu %.0f ms, %lu requests, %@", why,
        (CACurrentMediaTime() - startedAt) * 1000, (clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - startedCpu) / 1e6,
        (unsigned long)(DrainRequests() - requestsBefore), host ? @"headless" : @"screen"]);
    void (^done)(BOOL) = finished;
    finished = nil;
    askPending = hostIdle = NO;
    closeHost();
    pumpIfBusy();
    done(success);
}

void DrainBackgroundRun(void (^done)(BOOL)) {
    if (finished) { done(YES); return; }
    finished = [done copy];
    run++;
    startedAt = CACurrentMediaTime();
    startedCpu = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID);
    requestsBefore = DrainRequests();
    schedule();
    // Locked, a token that can't be read would pass for none and sign the account out.
    DrainKeychain keys = DrainKeychainState();
    if (keys != DrainSignedIn) { finish(YES, keys == DrainLocked ? @"keychain locked" : @"signed out"); return; }
    if (DrainHasScreen()) {
        if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) { finish(YES, @"in front"); return; }
        askPending = !DrainSendNow(InSync, @"");
    } else {
        host = blood_ios_open(NULL, 0);
        if (!host) { finish(NO, @"cannot open"); return; }
        hostEvent(InSync);
    }
    pumpIfBusy();
    NSUInteger this = run;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(DrainRunLimit(Longest) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (run == this) finish(NO, @"out of time");
    });
}

void DrainBackgroundExpire(void) { finish(NO, @"expired"); }

void DrainBackgroundIdle(BOOL failed) { finish(!failed, failed ? @"failed" : @"done"); }

void DrainBackgroundStopHeadless(void) {
    if (host) finish(YES, @"screen connected");
}

// ---- leaving and coming back ----

static void left(void) {
    schedule();
    if (!DrainHasScreen()) return;
    if (!DrainSendNow(InBackground, @"")) DrainTell(InBackground, @"");
    if (!DrainStillSending() || sending != UIBackgroundTaskInvalid) return;
    sending = [UIApplication.sharedApplication beginBackgroundTaskWithName:@"send" expirationHandler:^{ endSending(@"expired"); }];
    DrainLog(@"leaving: still sending");
    pumpIfBusy();
}

void DrainBackgroundRegister(void) {
    sending = UIBackgroundTaskInvalid;
    BOOL registered = [BGTaskScheduler.sharedScheduler registerForTaskWithIdentifier:Identifier usingQueue:dispatch_get_main_queue()
                                                                       launchHandler:^(BGTask *task) {
        task.expirationHandler = ^{ dispatch_async(dispatch_get_main_queue(), ^{ DrainBackgroundExpire(); }); };
        DrainBackgroundRun(^(BOOL success) { [task setTaskCompletedWithSuccess:success]; });
    }];
    if (!registered) DrainLog(@"refresh not registered");
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:NSOperationQueue.mainQueue
                    usingBlock:^(NSNotification *note) { left(); }];
    [center addObserverForName:UIApplicationWillEnterForegroundNotification object:nil queue:NSOperationQueue.mainQueue
                    usingBlock:^(NSNotification *note) { endSending(@"back"); }];
    // In front the phone is unlocked, so what was kept the old way can be moved.
    [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue
                    usingBlock:^(NSNotification *note) { DrainKeychainMigrate(); }];
}
