#import "Testing.h"
#import "Background.h"
#import <notify.h>

NSTimeInterval DrainRunLimit(NSTimeInterval usual) {
#if TARGET_OS_SIMULATOR
    NSString *set = NSProcessInfo.processInfo.environment[@"DRAIN_RUN_LIMIT"];
    if (set) return set.doubleValue;
#endif
    return usual;
}

#if TARGET_OS_SIMULATOR
#import <Security/Security.h>
#import <WebKit/WebKit.h>

void DrainTestWipe(void) {
    if (![NSProcessInfo.processInfo.arguments containsObject:@"--wipe"]) return;
    SecItemDelete((__bridge CFDictionaryRef)@{
        (__bridge id)kSecClass : (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService : @"drain",
    });
    for (NSNumber *folder in @[ @(NSDocumentDirectory), @(NSCachesDirectory), @(NSApplicationSupportDirectory) ]) {
        NSString *dir = NSSearchPathForDirectoriesInDomains(folder.unsignedIntegerValue, NSUserDomainMask, YES).firstObject;
        for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil])
            [NSFileManager.defaultManager removeItemAtPath:[dir stringByAppendingPathComponent:name] error:nil];
    }
}

void DrainTestLog(NSString *line) {
    NSString *path = NSProcessInfo.processInfo.environment[@"DRAIN_LOG"];
    if (!path) return;
    NSString *before = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @"";
    [[before stringByAppendingFormat:@"%@\n", line] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static BOOL flagged(NSString *variable) {
    NSString *path = NSProcessInfo.processInfo.environment[variable];
    return path && [NSFileManager.defaultManager fileExistsAtPath:path];
}

BOOL DrainTestLocked(void) { return flagged(@"DRAIN_KEYCHAIN_LOCKED"); }

BOOL DrainTestDelaysScreen(void (^open)(void)) {
    NSString *delay = NSProcessInfo.processInfo.environment[@"DRAIN_SCENE_DELAY"];
    if (!delay) return NO;
    dispatch_async(dispatch_get_main_queue(), ^{ DrainBackgroundRun(^(BOOL success) {}); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), open);
    return YES;
}

void DrainTestTriggers(void) {
    int token;
    notify_register_dispatch("com.pablopunk.drain.test.sync", &token, dispatch_get_main_queue(), ^(int t) {
        DrainBackgroundRun(^(BOOL success) {});
    });
    notify_register_dispatch("com.pablopunk.drain.test.expire", &token, dispatch_get_main_queue(), ^(int t) {
        DrainBackgroundExpire();
    });
}

/// The mail on the made-up server of the account `ada`, a line each, `id|from|subject`, oldest
/// first, from the file DRAIN_NET_MAIL names.
static NSArray<NSArray<NSString *> *> *served(void) {
    NSString *path = NSProcessInfo.processInfo.environment[@"DRAIN_NET_MAIL"];
    NSString *text = path ? [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] : nil;
    NSMutableArray *mails = [NSMutableArray array];
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSArray *parts = [line componentsSeparatedByString:@"|"];
        if (parts.count == 3) [mails addObject:parts];
    }
    return mails;
}

static NSString *json(id object) {
    return [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:object options:0 error:nil] encoding:NSUTF8StringEncoding];
}

/// Nil for what is not about mail. The history id is one more than the mails there are.
static NSString *mailReply(NSURL *url, BOOL ada) {
    NSArray<NSArray<NSString *> *> *mails = ada ? served() : @[];
    NSString *path = url.path;
    if ([path hasSuffix:@"/history"]) {
        NSInteger from = 1;
        for (NSURLQueryItem *item in [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].queryItems)
            if ([item.name isEqualToString:@"startHistoryId"]) from = item.value.integerValue;
        NSMutableArray *added = [NSMutableArray array];
        for (NSInteger i = MAX(from - 1, 0); i < (NSInteger)mails.count; i++)
            [added addObject:@{ @"messagesAdded" : @[ @{ @"message" : @{ @"id" : mails[i][0], @"labelIds" : @[ @"INBOX", @"UNREAD" ] } } ] }];
        NSString *now = [NSString stringWithFormat:@"%lu", (unsigned long)MAX(mails.count + 1, (NSUInteger)from)];
        return json(@{ @"history" : added, @"historyId" : now });
    }
    if ([path hasSuffix:@"/messages"]) {
        NSMutableArray *ids = [NSMutableArray array];
        for (NSArray *mail in mails) [ids insertObject:@{ @"id" : mail[0] } atIndex:0];
        return json(@{ @"messages" : ids });
    }
    for (NSUInteger i = 0; i < mails.count; i++) {
        if (![path hasSuffix:[@"/messages/" stringByAppendingString:mails[i][0]]]) continue;
        return json(@{
            @"id" : mails[i][0], @"labelIds" : @[ @"INBOX", @"UNREAD" ], @"snippet" : @"made up",
            @"internalDate" : [NSString stringWithFormat:@"%lu", 1800000000000UL + i * 60000],
            @"payload" : @{ @"headers" : @[ @{ @"name" : @"From", @"value" : mails[i][1] }, @{ @"name" : @"Subject", @"value" : mails[i][2] } ] },
        });
    }
    return nil;
}

static NSString *log_path(void) { return NSProcessInfo.processInfo.environment[@"DRAIN_NET_STUB"]; }

@interface DrainStub : NSURLProtocol
@end
@implementation DrainStub {
    BOOL held;
}
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }

- (NSString *)body {
    NSInputStream *in = self.request.HTTPBodyStream;
    if (!in) return [[NSString alloc] initWithData:self.request.HTTPBody ?: NSData.data encoding:NSUTF8StringEncoding];
    NSMutableData *all = [NSMutableData data];
    uint8_t some[1024];
    [in open];
    for (NSInteger n; (n = [in read:some maxLength:sizeof some]) > 0;) [all appendBytes:some length:n];
    [in close];
    return [[NSString alloc] initWithData:all encoding:NSUTF8StringEncoding];
}

- (void)startLoading {
    // While the file DRAIN_NET_HANG names exists nothing is answered. One that says `drop` then
    // loses the connection of what it held.
    NSString *hang = NSProcessInfo.processInfo.environment[@"DRAIN_NET_HANG"];
    NSString *how = hang ? [NSString stringWithContentsOfFile:hang encoding:NSUTF8StringEncoding error:nil] : nil;
    if (how) {
        held = held || [how isEqualToString:@"drop"];
        [self performSelector:@selector(startLoading) withObject:nil afterDelay:0.2];
        return;
    }
    if (held) {
        [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNetworkConnectionLost userInfo:nil]];
        return;
    }
    // While the file DRAIN_NET_FAIL names exists there is no network.
    NSString *down = NSProcessInfo.processInfo.environment[@"DRAIN_NET_FAIL"];
    if (down && [NSFileManager.defaultManager fileExistsAtPath:down]) {
        [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:nil]];
        return;
    }
    NSString *path = self.request.URL.path;
    NSString *reply = @"{}";
    // The made-up tokens end in the account's name, which the access token carries on.
    NSString *who = @"";
    NSInteger status = 200;
    if ([path hasSuffix:@"/token"]) {
        for (NSString *pair in [[self body] componentsSeparatedByString:@"&"]) {
            if ([pair hasPrefix:@"refresh_token="]) who = [pair componentsSeparatedByString:@"-"].lastObject;
            if (![pair hasPrefix:@"client_id="]) continue;
            NSString *line = [[pair substringFromIndex:10] stringByAppendingString:@"\n"];
            NSString *before = [NSString stringWithContentsOfFile:log_path() encoding:NSUTF8StringEncoding error:nil] ?: @"";
            [[before stringByAppendingString:line] writeToFile:log_path() atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
        reply = [NSString stringWithFormat:@"{\"access_token\":\"test-%@\",\"expires_in\":3600}", who];
        // DRAIN_NET_REFUSE names the accounts whose client Google no longer takes.
        if ([NSProcessInfo.processInfo.environment[@"DRAIN_NET_REFUSE"] containsString:who]) {
            status = 401;
            reply = @"{\"error\":\"invalid_client\"}";
        }
    } else if ([path hasSuffix:@"/profile"]) {
        who = [[self.request valueForHTTPHeaderField:@"Authorization"] componentsSeparatedByString:@"-"].lastObject;
        reply = [NSString stringWithFormat:@"{\"emailAddress\":\"%@@example.org\",\"historyId\":\"1\"}", who];
    } else {
        BOOL ada = [[self.request valueForHTTPHeaderField:@"Authorization"] hasSuffix:@"-ada"];
        reply = mailReply(self.request.URL, ada) ?: reply;
    }
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:nil];
    [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:[reply dataUsingEncoding:NSUTF8StringEncoding]];
    [self.client URLProtocolDidFinishLoading:self];
}
- (void)stopLoading { [NSObject cancelPreviousPerformRequestsWithTarget:self]; }
@end

void DrainTestNet(NSURLSessionConfiguration *configuration) {
    if (log_path()) configuration.protocolClasses = @[ DrainStub.class ];
}

@interface DrainProbe : NSObject
@property(nonatomic) NSString *path;
@property(nonatomic) NSMutableString *lines;
@property(nonatomic) CFTimeInterval woke, busy;
@property(nonatomic) NSUInteger frames;
@end

static UIView *find(UIView *in, Class kind) {
    if ([in isKindOfClass:kind]) return in;
    for (UIView *view in in.subviews) {
        UIView *found = find(view, kind);
        if (found) return found;
    }
    return nil;
}

@implementation DrainProbe

- (void)frame:(CADisplayLink *)link {
    UIScrollView *list = nil;
    WKWebView *page = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            list = list ?: (UIScrollView *)find(window, NSClassFromString(@"DrainScroll"));
            page = page ?: (WKWebView *)find(window, WKWebView.class);
        }
    }
    CFTimeInterval now = CACurrentMediaTime();
    CFTimeInterval busy = self.busy + (self.woke ? now - self.woke : 0);
    self.busy = 0;
    if (self.woke) self.woke = now;
    [self.lines appendFormat:@"%.4f %.1f %.1f %.2f %.4f %d %.1f %d\n", link.timestamp, list.contentOffset.y,
        page ? page.scrollView.contentOffset.y : 0, busy * 1000,
        page ? page.scrollView.decelerationRate : list.decelerationRate, UIAccessibilityIsReduceMotionEnabled(),
        list.contentOffset.y + list.adjustedContentInset.top, list.refreshControl.refreshing];
    if (++self.frames % 30 == 0) [self.lines writeToFile:self.path atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

@end

void DrainTestProbe(void) {
    NSString *path = NSProcessInfo.processInfo.environment[@"DRAIN_PROBE"];
    if (!path) return;
    static DrainProbe *probe;
    probe = [DrainProbe new];
    probe.path = path;
    probe.lines = [NSMutableString string];
    CFRunLoopObserverRef work = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopAfterWaiting | kCFRunLoopBeforeWaiting,
        true, 0, ^(CFRunLoopObserverRef observer, CFRunLoopActivity activity) {
        if (activity == kCFRunLoopAfterWaiting) probe.woke = CACurrentMediaTime();
        else if (probe.woke) {
            probe.busy += CACurrentMediaTime() - probe.woke;
            probe.woke = 0;
        }
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), work, kCFRunLoopCommonModes);
    CADisplayLink *link = [CADisplayLink displayLinkWithTarget:probe selector:@selector(frame:)];
    link.preferredFrameRateRange = CAFrameRateRangeMake(80, 120, 120);
    [link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
#endif
