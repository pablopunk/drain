#import "Testing.h"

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

static NSString *log_path(void) { return NSProcessInfo.processInfo.environment[@"DRAIN_NET_STUB"]; }

@interface DrainStub : NSURLProtocol
@end
@implementation DrainStub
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
    }
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:nil];
    [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:[reply dataUsingEncoding:NSUTF8StringEncoding]];
    [self.client URLProtocolDidFinishLoading:self];
}
- (void)stopLoading {}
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
