// What drain asks of iOS: HTTPS (URLSession), the Keychain, Safari and Google's sign-in, the mail
// reader (WKWebView), remote images and the system's menus. Everything here runs on the main
// thread, except the image fetches.
#import "Platform.h"
#import "Background.h"
#import "Keychain.h"
#import "Chrome.h"
#import "Scanner.h"
#import "Testing.h"
#import <AuthenticationServices/AuthenticationServices.h>
#import <Network/Network.h>
#import <QuickLook/QuickLook.h>
#import <SafariServices/SafariServices.h>
#import <Security/Security.h>
#import <WebKit/WebKit.h>
// The desktop reader's rules for which images are fetched, and how a page is prepared.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunused-function"
#include "drain-images.h"
#pragma clang diagnostic pop

// `loop.blood`'s codes, both ways.
enum { OutLog, OutReader, OutReaderHide, OutImages, OutSheet, OutPrompt, OutCloseBrowser, OutFrame, OutHaptic, OutScan, OutScanState, OutScanDone, OutChrome, OutScrollBy, OutStrips, OutFavicons, OutCodes, OutCodesDone, OutIdle };
enum { InAppearance = 1001, InForeground, InSheet, InReaderSwipe, InReport, InImages, InPrompt, InScanned = 1009, InFavicons = 1013, InOnline = 1015 };

static __weak UIViewController *screen;

static NSString *string(const uint8_t *p, size_t n) {
    return [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding] ?: @"";
}

static void logLine(NSString *line);
void DrainLog(NSString *line) { logLine(line); }

static void logLine(NSString *line) {
    NSLog(@"drain: %@", line);
#if TARGET_OS_SIMULATOR
    DrainTestLog(line);
#endif
    NSString *dir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *path = [dir stringByAppendingPathComponent:@"drain.log"];
    NSData *data = [[NSString stringWithFormat:@"%.3f %@\n", CACurrentMediaTime(), line] dataUsingEncoding:NSUTF8StringEncoding];
    NSFileHandle *file = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!file) { [data writeToFile:path atomically:NO]; return; }
    [file seekToEndOfFile];
    [file writeData:data];
    [file closeFile];
}

// ---- the surface ----

@protocol DrainSurface
- (BOOL)send:(uint32_t)kind mods:(uint32_t)mods a:(int32_t)a b:(int32_t)b text:(NSData *)text;
- (uint64_t)handle;
@end

// Blood's surface, which `Chrome.m` moves into the list's scroll view.
static __weak UIView<DrainSurface> *blood;

static UIView<DrainSurface> *surfaceView(void) { return blood; }

// Events for Blood wait here while it is busy with another, or not up yet.
static NSMutableArray<NSArray *> *waiting;

static void flush(void) {
    static BOOL again;
    UIView<DrainSurface> *surface = surfaceView();
    while (waiting.count) {
        NSArray *next = waiting.firstObject;
        if (![surface send:[next[0] unsignedIntValue] mods:0 a:0 b:0 text:next[1]]) break;
        [waiting removeObjectAtIndex:0];
    }
    if (waiting.count && !again) {
        again = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            again = NO;
            flush();
        });
    }
}

static void tell(uint32_t kind, NSString *text) {
    if (!waiting) waiting = [NSMutableArray array];
    [waiting addObject:@[ @(kind), [text dataUsingEncoding:NSUTF8StringEncoding] ]];
    dispatch_async(dispatch_get_main_queue(), ^{ flush(); });
}

void DrainTell(uint32_t kind, NSString *text) { tell(kind, text); }

BOOL DrainSendNow(uint32_t kind, NSString *text) {
    return [surfaceView() send:kind mods:0 a:0 b:0 text:[text dataUsingEncoding:NSUTF8StringEncoding]];
}

/// A tick, so that answers and timers are seen while the screen is still.
static void tick(void) {
    UIView<DrainSurface> *surface = surfaceView();
    CGSize size = surface.bounds.size;
    if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive && size.width > 0)
        [surface send:1 mods:0 a:(int32_t)lrint(floor(size.width) * 16) b:(int32_t)lrint(floor(size.height) * 16) text:nil];
}

void DrainTick(void) { tick(); }

BOOL DrainHasScreen(void) { return screen != nil; }

// `main.blood`.
extern bool drain_ios_sending(uint64_t handle);

BOOL DrainStillSending(void) {
    uint64_t handle = [surfaceView() handle];
    return handle && drain_ios_sending(handle);
}

static NSUInteger requests;
NSUInteger DrainRequests(void) { return requests; }

static UIViewController *top(void) {
    UIViewController *at = screen.navigationController ?: screen;
    while (at.presentedViewController && !at.presentedViewController.beingDismissed) at = at.presentedViewController;
    return at;
}

static __weak UIView *tapped;
static CGRect tappedAt;

void DrainTapped(UIView *view, CGRect at) {
    tapped = view;
    tappedAt = at;
}

/// Shows a menu pointing at what was tapped, or at the screen's foot when that is gone.
static void present(UIAlertController *menu) {
    UIView *over = top().view;
    BOOL there = tapped.window && [tapped isDescendantOfView:over];
    UIPopoverPresentationController *from = menu.popoverPresentationController;
    from.sourceView = there ? tapped : over;
    from.sourceRect = there ? tappedAt : CGRectMake(CGRectGetMidX(over.bounds), CGRectGetMaxY(over.bounds) - 80, 1, 1);
    // Over or under it, never beside.
    from.permittedArrowDirections = UIPopoverArrowDirectionUp | UIPopoverArrowDirectionDown;
    tapped = nil;
    [top() presentViewController:menu animated:YES completion:nil];
}

// ---- requests ----

@interface DrainJob : NSObject
@property(nonatomic) int32_t code;
@property(nonatomic) NSData *out;
@property(nonatomic) NSMutableSet<NSURLSessionTask *> *tasks;
@property(nonatomic) NSUInteger left;
@property(nonatomic) BOOL dropped;
@end
@implementation DrainJob
- (instancetype)init {
    if ((self = [super init])) { _code = -1; _out = [NSData data]; _tasks = [NSMutableSet set]; }
    return self;
}
- (void)done:(int32_t)code out:(NSData *)out {
    self.code = code;
    self.out = out ?: [NSData data];
}
@end

static NSMutableDictionary<NSNumber *, DrainJob *> *jobs;

@interface Http : NSObject <NSURLSessionTaskDelegate>
@end
@implementation Http
// A redirect is an answer, as it is to `curl`: the token goes nowhere else.
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))done {
    done(nil);
}
@end

static NSURLSession *session(void) {
    static NSURLSession *kept;
    if (!kept) {
        NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        c.HTTPMaximumConnectionsPerHost = 8;
        c.HTTPShouldSetCookies = NO;
        c.HTTPCookieStorage = nil;
        c.URLCache = nil;
#if TARGET_OS_SIMULATOR
        DrainTestNet(c);
#endif
        kept = [NSURLSession sessionWithConfiguration:c delegate:[Http new] delegateQueue:NSOperationQueue.mainQueue];
    }
    return kept;
}

/// `curl`'s exit codes, which drain puts in words.
static int32_t failure(NSError *error) {
    switch (error.code) {
        case NSURLErrorCannotFindHost: case NSURLErrorDNSLookupFailed: return 6;
        case NSURLErrorCannotConnectToHost: case NSURLErrorNotConnectedToInternet: case NSURLErrorNetworkConnectionLost: return 7;
        case NSURLErrorTimedOut: case NSURLErrorCancelled: return 28;
        case NSURLErrorSecureConnectionFailed: case NSURLErrorServerCertificateUntrusted: return 60;
        default: return 1;
    }
}

/// One call, retried up to `tries` more times when the server asks to slow down.
static void fetch(DrainJob *job, NSURLRequest *request, int tries, int seconds, void (^done)(NSData *, NSInteger, NSError *)) {
    if (job.dropped) return;
    __block NSURLSessionDataTask *task = nil;
    requests++;
    task = [session() dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        [job.tasks removeObject:task];
        task = nil;
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        NSInteger status = error ? 0 : http.statusCode;
        logLine([NSString stringWithFormat:@"http %@%@ %ld%@", request.URL.host, request.URL.path, (long)status,
                 error ? [NSString stringWithFormat:@" error %ld", (long)error.code] : @""]);
        if (tries > 0 && (status == 408 || status == 429 || (status >= 500 && status <= 504))) {
            NSInteger asked = [[http valueForHTTPHeaderField:@"Retry-After"] integerValue];
            double wait = asked > 0 ? MIN(asked, 60) : 1 << (3 - tries);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                fetch(job, request, tries - 1, seconds, done);
            });
            return;
        }
        done(data, status, error);
        DrainBackgroundWake();
    }];
    [job.tasks addObject:task];
    NSURLSessionDataTask *running = task;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, seconds * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (running.state == NSURLSessionTaskStateRunning) [running cancel];
    });
    [task resume];
}

/// A `drain.curl.Request` as JSON. The output is what `curl` would print.
static void http(DrainJob *job, NSString *json) {
    NSDictionary *r = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    NSArray<NSString *> *urls = r[@"urls"];
    NSString *token = r[@"token"], *body = [r[@"body"] isKindOfClass:NSString.class] ? r[@"body"] : nil, *dir = r[@"dir"];
    int seconds = [r[@"seconds"] intValue] ?: 60;
    NSMutableArray<NSURLRequest *> *requests = [NSMutableArray array];
    for (NSString *text in urls) {
        NSURL *url = [NSURL URLWithString:text];
        if (![url.scheme isEqualToString:@"https"]) { [job done:1 out:nil]; return; }
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
        request.timeoutInterval = seconds;
        if (token.length) [request setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
        if (body) {
            request.HTTPMethod = @"POST";
            request.HTTPBody = [body dataUsingEncoding:NSUTF8StringEncoding];
            [request setValue:[r[@"json"] boolValue] ? @"application/json" : @"application/x-www-form-urlencoded"
                forHTTPHeaderField:@"Content-Type"];
        }
        [requests addObject:request];
    }
    if (!dir.length) {
        if (requests.count != 1) { [job done:1 out:nil]; return; }
        fetch(job, requests.firstObject, 0, seconds, ^(NSData *data, NSInteger status, NSError *error) {
            if (error) { [job done:failure(error) out:nil]; return; }
            NSMutableData *out = [data mutableCopy] ?: [NSMutableData data];
            [out appendData:[[NSString stringWithFormat:@"\n%ld", (long)status] dataUsingEncoding:NSUTF8StringEncoding]];
            [job done:0 out:out];
        });
        return;
    }
    job.left = requests.count;
    if (!job.left) { [job done:0 out:nil]; return; }
    __block int32_t worst = 0;
    [requests enumerateObjectsUsingBlock:^(NSURLRequest *request, NSUInteger i, BOOL *stop) {
        fetch(job, request, 3, seconds, ^(NSData *data, NSInteger status, NSError *error) {
            NSString *path = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%lu.json", (unsigned long)i]];
            if (error) worst = failure(error);
            else if (![data ?: [NSData data] writeToFile:path atomically:NO]) worst = 23;
            if (--job.left == 0) [job done:worst out:nil];
        });
    }];
}

// ---- the Keychain ----

static void keychain(DrainJob *job, NSString *op, NSString *account, NSString *secret) {
    OSStatus status;
    if ([op isEqualToString:@"lookup"]) {
        NSMutableDictionary *query = DrainKeychainItem(account);
        query[(__bridge id)kSecReturnData] = @YES;
        CFTypeRef found = NULL;
        status = DrainKeychainRead(query, &found);
        // Locked is not "no token": the answer waits for the unlock.
        if (status == errSecInteractionNotAllowed) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                if (!job.dropped) keychain(job, op, account, secret);
            });
            return;
        }
        if (status == errSecSuccess) { [job done:0 out:CFBridgingRelease(found)]; return; }
        if (status != errSecItemNotFound) logLine([NSString stringWithFormat:@"keychain lookup %d", (int)status]);
        [job done:1 out:nil];
        return;
    }
    status = SecItemDelete((__bridge CFDictionaryRef)DrainKeychainItem(account));
    if (status == errSecItemNotFound) status = errSecSuccess;
    if ([op isEqualToString:@"store"] && status == errSecSuccess) {
        NSMutableDictionary *add = DrainKeychainItem(account);
        add[(__bridge id)kSecValueData] = [secret dataUsingEncoding:NSUTF8StringEncoding];
        add[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
        status = SecItemAdd((__bridge CFDictionaryRef)add, NULL);
    }
    if (status != errSecSuccess) logLine([NSString stringWithFormat:@"keychain %@ %d", op, (int)status]);
    [job done:status == errSecSuccess ? 0 : 1 out:nil];
}

// ---- the browser and the sign-in ----

@interface Preview : NSObject <QLPreviewControllerDataSource>
@property(nonatomic) NSURL *file;
@end
@implementation Preview
- (NSInteger)numberOfPreviewItemsInPreviewController:(QLPreviewController *)controller { return 1; }
- (id<QLPreviewItem>)previewController:(QLPreviewController *)controller previewItemAtIndex:(NSInteger)index { return self.file; }
@end

static BOOL openTarget(NSString *target) {
    static Preview *preview;
    if ([target hasPrefix:@"/"]) {
        preview = [Preview new];
        preview.file = [NSURL fileURLWithPath:target];
        QLPreviewController *viewer = [QLPreviewController new];
        viewer.dataSource = preview;
        [top() presentViewController:viewer animated:YES completion:nil];
        return YES;
    }
    NSURL *url = [NSURL URLWithString:target];
    if ([url.scheme isEqualToString:@"https"] || [url.scheme isEqualToString:@"http"]) {
        [top() presentViewController:[[SFSafariViewController alloc] initWithURL:url] animated:YES completion:nil];
        return YES;
    }
    if ([url.scheme isEqualToString:@"mailto"]) {
        [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
        return YES;
    }
    return NO;
}

@interface Anchor : NSObject <ASWebAuthenticationPresentationContextProviding>
@end
@implementation Anchor
- (ASPresentationAnchor)presentationAnchorForWebAuthenticationSession:(ASWebAuthenticationSession *)session { return top().view.window; }
@end

static ASWebAuthenticationSession *auth;
static NSString *authed;
/// The scheme a sign-in under way is waiting on.
static NSString *awaited;

static BOOL authStart(NSString *address, NSString *scheme) {
    static Anchor *anchor;
    if (!anchor) anchor = [Anchor new];
    [auth cancel];
    authed = nil;
    NSURL *url = [NSURL URLWithString:address];
    if (!url) return NO;
    awaited = scheme;
    // Holds nothing secret: the verifier stays in the app.
    logLine([@"auth url " stringByAppendingString:address]);
    // `--signin` signs in from another browser: no sheet, and the redirect comes back by openURL.
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--signin"]) return YES;
    __block ASWebAuthenticationSession *mine = nil;
    mine = [[ASWebAuthenticationSession alloc] initWithURL:url callbackURLScheme:scheme
                                        completionHandler:^(NSURL *back, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (auth != mine) return;
            authed = back.absoluteString ?: @"cancelled";
            auth = nil;
            mine = nil;
            tick();
        });
    }];
    auth = mine;
    auth.presentationContextProvider = anchor;
    return [auth start];
}

void DrainOpenURL(NSURL *url) {
    if (!awaited || [url.scheme caseInsensitiveCompare:awaited] != NSOrderedSame) return;
    logLine(@"auth redirect opened");
    ASWebAuthenticationSession *running = auth;
    auth = nil;
    [running cancel];
    awaited = nil;
    authed = url.absoluteString;
    tick();
}

// ---- the reader ----

@interface Reader : NSObject <WKNavigationDelegate, UIGestureRecognizerDelegate>
@property(nonatomic) WKWebView *view;
@property(nonatomic) NSString *mail;
@property(nonatomic) NSString *supplied;
@property(nonatomic) BOOL theme, loading;
@property(nonatomic) NSUInteger generation;
@end

static WKContentWorld *world(void) {
    static WKContentWorld *kept;
    if (!kept) kept = [WKContentWorld worldWithName:@"drain"];
    return kept;
}

@implementation Reader
- (void)webView:(WKWebView *)view decidePolicyForNavigationAction:(WKNavigationAction *)action decisionHandler:(void (^)(WKNavigationActionPolicy))decide {
    // The document handed to the view, and nothing after it: a link is asked about, never followed.
    BOOL first = self.loading && action.targetFrame.isMainFrame && [action.request.URL.absoluteString isEqualToString:@"about:blank"];
    if (first) self.loading = NO;
    decide(first ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
    NSURL *url = action.request.URL;
    if (action.navigationType != WKNavigationTypeLinkActivated) return;
    if (![@[ @"https", @"http", @"mailto" ] containsObject:url.scheme.lowercaseString ?: @""]) return;
    UIAlertController *ask = [UIAlertController alertControllerWithTitle:nil message:url.absoluteString
                                                         preferredStyle:UIAlertControllerStyleActionSheet];
    [ask addAction:[UIAlertAction actionWithTitle:@"Open link" style:UIAlertActionStyleDefault
                                          handler:^(UIAlertAction *a) { openTarget(url.absoluteString); }]];
    [ask addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    present(ask);
}

- (void)webView:(WKWebView *)view didFinishNavigation:(WKNavigation *)navigation {
    NSString *mail = self.mail;
    NSUInteger generation = self.generation;
    [view callAsyncJavaScript:[NSString stringWithUTF8String:DI_PREPARE] arguments:@{@"lines" : self.supplied}
                      inFrame:nil inContentWorld:world() completionHandler:^(id value, NSError *error) {
        if (generation != self.generation) return;
        if (error || ![value isKindOfClass:NSString.class]) { logLine(@"reader: could not prepare"); return; }
        static char wanted[500000];
        di_report([value UTF8String], wanted, sizeof wanted);
        tell(InReport, [NSString stringWithFormat:@"%@\n%s", mail, wanted]);
        [self fit:view];
        [DrainReaderScreen() adopt:view];
        view.hidden = NO;
    }];
}

/// Zooms out a mail laid out wider than the screen, and drops the colors the theme must beat.
- (void)fit:(WKWebView *)view {
    NSString *script = [NSString stringWithFormat:
        @"(function () {"
         "  if (%d) document.querySelectorAll('[style]').forEach(function (e) {"
         "    ['color','background-color','background-image','border-top-color','border-right-color',"
         "     'border-bottom-color','border-left-color','text-shadow','box-shadow'].forEach(function (p) {"
         "      if (e.style.getPropertyPriority(p) === 'important') e.style.removeProperty(p);"
         "    });"
         "  });"
         "  var wide = document.documentElement.scrollWidth;"
         "  if (wide > window.innerWidth + 2) document.querySelector('meta[name=viewport]').setAttribute('content', 'width=' + Math.min(wide, 1400));"
         "})()", self.theme ? 1 : 0];
    [view evaluateJavaScript:script inFrame:nil inContentWorld:world() completionHandler:nil];
}

- (void)swiped:(UISwipeGestureRecognizer *)swipe {
    tell(InReaderSwipe, swipe.direction == UISwipeGestureRecognizerDirectionLeft ? @"next" : @"archive");
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)one shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}
/// Every touch passes here on its way to the swipes: a link's menu points at where it was.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)swipe shouldReceiveTouch:(UITouch *)touch {
    CGPoint at = [touch locationInView:swipe.view];
    DrainTapped(swipe.view, CGRectMake(at.x - 1, at.y - 12, 2, 24));
    return YES;
}
@end

static Reader *reader;

/// `rgb(r,g,b)`, the only form drain passes, rebuilt from numbers so nothing reaches the CSS as is.
static NSString *color(NSString *text) {
    int r, g, b, used = 0;
    const char *s = text.UTF8String ?: "";
    if (sscanf(s, "rgb(%3d,%3d,%3d)%n", &r, &g, &b, &used) != 3 || !used || s[used]) return @"rgb(128,128,128)";
    return [NSString stringWithFormat:@"rgb(%d,%d,%d)", r & 255, g & 255, b & 255];
}

/// The mail behind a policy and drain's style, both ahead of anything it says, as the desktop's
/// reader does it.
static NSString *document(NSDictionary *page) {
    NSString *email = page[@"html"];
    NSMutableString *css = [NSMutableString stringWithString:
        @"html{-webkit-text-size-adjust:100%}body{margin:0;padding:12px 16px;overflow-wrap:break-word;font:-apple-system-body}"
         "img{max-width:100% !important;height:auto}"];
    [css appendFormat:@":root{color-scheme:%@ !important}", [page[@"scheme"] isEqual:@"light"] ? @"light" : @"dark"];
    if ([page[@"mode"] isEqual:@"theme"]) {
        [css appendFormat:
            @":root{background:%@ !important}"
             "body,body *{color:%@ !important;background-color:transparent !important;background-image:none !important;"
             "border-color:%@ !important;text-shadow:none !important;box-shadow:none !important}"
             "body a,body a *{color:%@ !important}",
            color(page[@"background"]), color(page[@"text"]), color(page[@"muted"]), color(page[@"accent"])];
    } else {
        // As sent, which is on white.
        [css appendString:@":root{color-scheme:light !important;background:#fff !important}"];
    }
    NSString *body = [email stringByReplacingOccurrencesOfString:@"<link" withString:@"<nolink"
                                                         options:NSCaseInsensitiveSearch range:NSMakeRange(0, email.length)];
    return [NSString stringWithFormat:
        @"<!DOCTYPE html><meta charset=\"utf-8\">"
         "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'; form-action 'none'; frame-src 'none'\">"
         "<meta http-equiv=\"x-dns-prefetch-control\" content=\"off\">"
         "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
         "<style>@layer drain{%@}</style>%@", css, body];
}

/// Blocks every load but what is inside the document. Without the rules, nothing is shown.
static void rules(void (^ready)(WKContentRuleList *)) {
    static WKContentRuleList *kept;
    if (kept) { ready(kept); return; }
    NSString *json = @"[{\"trigger\":{\"url-filter\":\".*\"},\"action\":{\"type\":\"block\"}},"
                      "{\"trigger\":{\"url-filter\":\"^data:\"},\"action\":{\"type\":\"ignore-previous-rules\"}},"
                      "{\"trigger\":{\"url-filter\":\"^about:\"},\"action\":{\"type\":\"ignore-previous-rules\"}}]";
    [WKContentRuleListStore.defaultStore compileContentRuleListForIdentifier:@"drain" encodedContentRuleList:json
                                                           completionHandler:^(WKContentRuleList *list, NSError *error) {
        if (!list) { logLine(@"reader: no content rules"); return; }
        kept = list;
        ready(list);
    }];
}

static void hideReader(void) {
    reader.generation++;
    [DrainReaderScreen() reclaim];
    [reader.view removeFromSuperview];
    reader.view = nil;
}

static void showPage(NSDictionary *page) {
    if (!reader) reader = [Reader new];
    hideReader();
    NSUInteger generation = reader.generation;
    reader.mail = page[@"mail"];
    reader.supplied = page[@"supplied"];
    reader.theme = [page[@"mode"] isEqual:@"theme"];
    NSString *html = document(page);
    rules(^(WKContentRuleList *list) {
        if (generation != reader.generation) return;
        WKWebViewConfiguration *c = [WKWebViewConfiguration new];
        WKWebsiteDataStore *data = WKWebsiteDataStore.nonPersistentDataStore;
        // Anything that still tried the network would reach a proxy that isn't there.
        nw_proxy_config_t nowhere = nw_proxy_config_create_http_connect(nw_endpoint_create_host("127.0.0.1", "9"), NULL);
        data.proxyConfigurations = @[ nowhere ];
        c.websiteDataStore = data;
        c.defaultWebpagePreferences.allowsContentJavaScript = NO;
        c.preferences.javaScriptCanOpenWindowsAutomatically = NO;
        c.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeAll;
        c.dataDetectorTypes = WKDataDetectorTypeNone;
        [c.userContentController addContentRuleList:list];
        WKWebView *view = [[WKWebView alloc] initWithFrame:CGRectZero configuration:c];
        view.navigationDelegate = reader;
        view.opaque = NO;
        view.backgroundColor = UIColor.clearColor;
        view.scrollView.backgroundColor = UIColor.clearColor;
        view.allowsLinkPreview = NO;
        view.hidden = YES;
        view.accessibilityIdentifier = @"reader";
        for (NSNumber *way in @[ @(UISwipeGestureRecognizerDirectionLeft), @(UISwipeGestureRecognizerDirectionRight) ]) {
            UISwipeGestureRecognizer *swipe = [[UISwipeGestureRecognizer alloc] initWithTarget:reader action:@selector(swiped:)];
            swipe.direction = way.unsignedIntegerValue;
            swipe.delegate = reader;
            [swipe requireGestureRecognizerToFail:screen.navigationController.interactivePopGestureRecognizer];
            [view addGestureRecognizer:swipe];
        }
        reader.view = view;
        reader.loading = YES;
        view.frame = DrainReaderScreen().body.bounds;
        view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        // Safari's glide, not the quicker stop a web view starts with.
        view.scrollView.decelerationRate = UIScrollViewDecelerationRateNormal;
        [DrainReaderScreen().body addSubview:view];
        [view loadHTMLString:html baseURL:nil];
    });
}

// ---- remote images ----
//
// As on the desktop: https only, no cookie or referrer, redirects followed here, and every hop's
// host resolved first, refused unless all its addresses are public, and connected to at one of
// those addresses, so a second DNS answer can't move it.

/// GETs `u` from `address`, and returns the whole reply, headers included.
static NSData *fetchPinned(const di_url *u, NSString *address, double until) {
    nw_endpoint_t endpoint = nw_endpoint_create_host(address.UTF8String, "443");
    NSString *host = @(u->host);
    nw_parameters_t parameters = nw_parameters_create_secure_tcp(^(nw_protocol_options_t tls) {
        sec_protocol_options_set_tls_server_name(nw_tls_copy_sec_protocol_options(tls), host.UTF8String);
    }, NW_PARAMETERS_DEFAULT_CONFIGURATION);
    nw_parameters_set_prefer_no_proxy(parameters, true);
    nw_connection_t connection = nw_connection_create(endpoint, parameters);
    dispatch_queue_t queue = dispatch_queue_create("drain.image", DISPATCH_QUEUE_SERIAL);
    nw_connection_set_queue(connection, queue);
    NSString *rest = [[NSString alloc] initWithBytes:u->rest length:u->rest_len encoding:NSASCIIStringEncoding] ?: @"";
    if (![rest hasPrefix:@"/"]) rest = [@"/" stringByAppendingString:rest];
    // HTTP/1.0, so the body comes whole and the connection ends it.
    NSData *request = [[NSString stringWithFormat:
        @"GET %@ HTTP/1.0\r\nHost: %@\r\nUser-Agent: Mozilla/5.0\r\n"
         "Accept: image/webp,image/png,image/jpeg,image/gif\r\nConnection: close\r\n\r\n", rest, host]
        dataUsingEncoding:NSASCIIStringEncoding];
    dispatch_semaphore_t finished = dispatch_semaphore_create(0);
    NSMutableData *got = [NSMutableData data];
    __block BOOL whole = NO;
    __block void (^receive)(void) = nil;
    receive = ^{
        nw_connection_receive(connection, 1, 65536, ^(dispatch_data_t content, nw_content_context_t context, bool complete, nw_error_t error) {
            if (content) {
                dispatch_data_apply(content, ^bool(dispatch_data_t region, size_t offset, const void *bytes, size_t n) {
                    [got appendBytes:bytes length:n];
                    return true;
                });
            }
            if (got.length > DI_MAX_ONE + 65536) { dispatch_semaphore_signal(finished); return; }
            if (complete && !error) { whole = YES; dispatch_semaphore_signal(finished); return; }
            if (error) { dispatch_semaphore_signal(finished); return; }
            if (receive) receive();
        });
    };
    nw_connection_set_state_changed_handler(connection, ^(nw_connection_state_t state, nw_error_t error) {
        if (state == nw_connection_state_ready) {
            dispatch_data_t data = dispatch_data_create(request.bytes, request.length, queue, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
            nw_connection_send(connection, data, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, true, ^(nw_error_t e) {});
            if (receive) receive();
        } else if (state == nw_connection_state_failed || state == nw_connection_state_waiting) {
            dispatch_semaphore_signal(finished);
        }
    });
    nw_connection_start(connection);
    double left = until - CACurrentMediaTime();
    dispatch_semaphore_wait(finished, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(left, 0) * NSEC_PER_SEC)));
    nw_connection_cancel(connection);
    __block NSData *result = nil;
    dispatch_sync(queue, ^{
        receive = nil;
        if (whole) result = [got copy];
    });
    return result;
}

/// One image: `data:...`, or `tracker` or `failed`. `room` holds the bytes and pixels left.
static NSString *fetchImage(NSString *first, double deadline, long long room[2]) {
    NSString *url = first;
    double until = MIN(CACurrentMediaTime() + DI_SECONDS_ONE, deadline);
    for (int hop = 0; hop <= DI_REDIRECTS; hop++) {
        di_url u;
        const char *text = url.UTF8String;
        if (!di_parse_url(text, &u)) break;
        if (di_known_tracker(&u)) return @"tracker";
        char addresses[1024];
        if (!di_resolve(u.host, addresses, sizeof addresses)) break;
        NSString *address = [@(addresses) componentsSeparatedByString:@","].firstObject;
        address = [address stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"[]"]];
        NSData *reply = fetchPinned(&u, address, until);
        NSRange end = [reply rangeOfData:[@"\r\n\r\n" dataUsingEncoding:NSASCIIStringEncoding] options:0 range:NSMakeRange(0, reply.length)];
        if (!reply || end.location == NSNotFound) break;
        NSString *head = [[NSString alloc] initWithData:[reply subdataWithRange:NSMakeRange(0, end.location)] encoding:NSISOLatin1StringEncoding];
        NSArray<NSString *> *lines = [head componentsSeparatedByString:@"\r\n"];
        NSArray<NSString *> *status = [lines.firstObject componentsSeparatedByString:@" "];
        int code = status.count > 1 ? status[1].intValue : 0;
        if (code == 301 || code == 302 || code == 303 || code == 307 || code == 308) {
            NSString *next = nil;
            for (NSString *line in lines)
                if ([line.lowercaseString hasPrefix:@"location:"])
                    next = [[line substringFromIndex:9] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            next = next ? [NSURL URLWithString:next relativeToURL:[NSURL URLWithString:url]].absoluteString : nil;
            if (!next) break;
            url = next;
            continue;
        }
        NSData *body = [reply subdataWithRange:NSMakeRange(NSMaxRange(end), reply.length - NSMaxRange(end))];
        long w = 0, h = 0;
        const char *type = code == 200 && body.length <= DI_MAX_ONE ? di_sniff(body.bytes, body.length, &w, &h) : NULL;
        if (!type || w <= 0 || h <= 0) break;
        if (w <= 2 && h <= 2) return @"tracker";
        if (w > DI_MAX_SIDE || h > DI_MAX_SIDE || (long long)w * h > DI_MAX_ONE_PIXELS) break;
        @synchronized(screen) {
            if (room[0] < (long long)body.length || room[1] < (long long)w * h) return @"failed";
            room[0] -= body.length;
            room[1] -= (long long)w * h;
        }
        char *data = di_data_uri(type, body.bytes, body.length);
        if (!data) break;
        NSString *out = @(data);
        free(data);
        return out;
    }
    return @"failed";
}

static void images(NSString *mail, NSArray<NSString *> *urls) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<NSString *> *asked = urls.count > DI_MAX_IMAGES ? [urls subarrayWithRange:NSMakeRange(0, DI_MAX_IMAGES)] : urls;
        static long long room[2];
        room[0] = DI_MAX_ALL;
        room[1] = DI_MAX_ALL_PIXELS;
        double deadline = CACurrentMediaTime() + DI_SECONDS_ALL;
        NSMutableArray<NSString *> *results = [NSMutableArray array];
        for (NSUInteger i = 0; i < asked.count; i++) [results addObject:@"failed"];
        dispatch_group_t group = dispatch_group_create();
        dispatch_semaphore_t slots = dispatch_semaphore_create(DI_PARALLEL);
        for (NSUInteger i = 0; i < asked.count; i++) {
            dispatch_semaphore_wait(slots, DISPATCH_TIME_FOREVER);
            dispatch_group_async(group, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                NSString *result = CACurrentMediaTime() < deadline ? fetchImage(asked[i], deadline, room) : @"failed";
                @synchronized(results) { results[i] = result; }
                dispatch_semaphore_signal(slots);
            });
        }
        dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
        NSMutableString *reply = [NSMutableString stringWithFormat:@"%@\n%@\n", mail, [urls componentsJoinedByString:@" "]];
        for (NSUInteger i = 0; i < asked.count; i++) [reply appendFormat:@"%@\t%@\n", asked[i], results[i]];
        dispatch_async(dispatch_get_main_queue(), ^{ tell(InImages, reply); });
    });
}

// ---- menus ----

static void sheet(NSDictionary *ask) {
    NSString *ident = ask[@"id"], *title = ask[@"title"];
    // Moving accounts, either way.
    BOOL moving = [ident isEqualToString:@"transfer"] || [ident isEqualToString:@"move"];
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:nil message:title.length ? title : nil
        // What a transfer would save, or show, is a question of its own, not a menu.
        preferredStyle:moving ? UIAlertControllerStyleAlert : UIAlertControllerStyleActionSheet];
    [ask[@"options"] enumerateObjectsUsingBlock:^(NSString *option, NSUInteger i, BOOL *stop) {
        BOOL gone = [option isEqualToString:@"Sign out"] || [option isEqualToString:@"Remove"] || [option hasPrefix:@"Disconnect"];
        [menu addAction:[UIAlertAction actionWithTitle:option style:gone ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault
                                               handler:^(UIAlertAction *a) {
            tell(InSheet, [NSString stringWithFormat:@"%@\n%lu", ident, (unsigned long)i]);
        }]];
    }];
    [menu addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        // What was scanned is forgotten.
        if ([ident isEqualToString:@"transfer"]) tell(InSheet, @"transfer\n999");
    }]];
    present(menu);
}

static void prompt(NSDictionary *ask) {
    NSString *ident = ask[@"id"];
    DrainPrompt(ask, top(), ^(NSArray<NSString *> *texts) {
        NSMutableString *reply = [ident mutableCopy];
        for (NSString *text in texts)
            [reply appendFormat:@"\n%@", [text stringByReplacingOccurrencesOfString:@"\n" withString:@" "]];
        tell(InPrompt, reply);
    });
}

// ---- senders' favicons ----

// Fetched as the desktop's `FETCH_SCRIPT` does (favicon.blood): straight from each site, so only
// its name leaves the phone, https all the way, no cookie, at most 1 MiB and 8 seconds a file. The
// touch icon first, a PNG, then `favicon.ico`; an empty `.none` marks a site with neither.

static const NSUInteger IconMost = 1 << 20, IconsAtOnce = 4;

@interface DrainIcon : NSObject
@property(nonatomic) NSMutableData *data;
@property(nonatomic, copy) void (^done)(NSData *, NSError *);
@property(nonatomic) BOOL over;
@end
@implementation DrainIcon
@end

@interface DrainIcons : NSObject <NSURLSessionDataDelegate>
@property(nonatomic) NSMutableDictionary<NSNumber *, DrainIcon *> *under;
@end
@implementation DrainIcons
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))done {
    done([request.URL.scheme.lowercaseString isEqualToString:@"https"] ? request : nil);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    DrainIcon *icon = self.under[@(task.taskIdentifier)];
    [icon.data appendData:data];
    if (icon.data.length > IconMost) { icon.over = YES; [task cancel]; }
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    DrainIcon *icon = self.under[@(task.taskIdentifier)];
    [self.under removeObjectForKey:@(task.taskIdentifier)];
    NSInteger status = ((NSHTTPURLResponse *)task.response).statusCode;
    BOOL good = !error && !icon.over && status >= 200 && status < 300;
    if (icon.done) icon.done(good ? icon.data : nil, icon.over ? nil : error);
}
@end

static DrainIcons *icons;

/// A file from a site; `lost` says it failed for want of a network, which says nothing of the site.
static void iconGet(NSString *address, void (^done)(NSData *, BOOL lost)) {
    static NSURLSession *kept;
    if (!kept) {
        NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        c.HTTPShouldSetCookies = NO;
        c.HTTPCookieStorage = nil;
        c.URLCache = nil;
        c.URLCredentialStorage = nil;
        c.timeoutIntervalForResource = 8;
        // Says nothing of the phone.
        c.HTTPAdditionalHeaders = @{ @"User-Agent" : @"curl/8", @"Accept" : @"*/*", @"Accept-Language" : @"*" };
#if TARGET_OS_SIMULATOR
        DrainTestNet(c);
#endif
        icons = [DrainIcons new];
        icons.under = [NSMutableDictionary dictionary];
        kept = [NSURLSession sessionWithConfiguration:c delegate:icons delegateQueue:NSOperationQueue.mainQueue];
    }
    NSURL *url = [NSURL URLWithString:address];
    if (!url) { done(nil, NO); return; }
    NSURLSessionDataTask *task = [kept dataTaskWithURL:url];
    DrainIcon *icon = [DrainIcon new];
    icon.data = [NSMutableData data];
    icon.done = ^(NSData *data, NSError *error) {
        NSInteger code = error.code;
        done(data, code == NSURLErrorNotConnectedToInternet || code == NSURLErrorNetworkConnectionLost
            || code == NSURLErrorCannotFindHost || code == NSURLErrorDNSLookupFailed
            || code == NSURLErrorCannotConnectToHost || code == NSURLErrorDataNotAllowed
            || code == NSURLErrorInternationalRoamingOff);
    };
    icons.under[@(task.taskIdentifier)] = icon;
    [task resume];
}

static NSMutableArray<NSString *> *iconQueue;
static NSMutableSet<NSString *> *iconSites;
static NSUInteger iconsUnder;
static NSString *iconDir;

static void iconNext(void);

/// Atomically, so half a file is never read.
static void iconDone(NSString *site, NSString *kind, NSData *data) {
    if (kind) [data writeToFile:[iconDir stringByAppendingPathComponent:[site stringByAppendingString:kind]] atomically:YES];
    [iconSites removeObject:site];
    iconsUnder--;
    tell(InFavicons, site);
    iconNext();
}

static void iconNext(void) {
    while (iconsUnder < IconsAtOnce && iconQueue.count) {
        NSString *site = iconQueue.firstObject;
        [iconQueue removeObjectAtIndex:0];
        iconsUnder++;
        NSString *at = [iconDir stringByAppendingPathComponent:site];
        NSFileManager *files = NSFileManager.defaultManager;
        if ([files fileExistsAtPath:[at stringByAppendingString:@".png"]] || [files fileExistsAtPath:[at stringByAppendingString:@".ico"]]
            || [files fileExistsAtPath:[at stringByAppendingString:@".none"]]) {
            iconDone(site, nil, nil);
            continue;
        }
        iconGet([NSString stringWithFormat:@"https://%@/apple-touch-icon.png", site], ^(NSData *png, BOOL lost) {
            if (png.length > 4 && memcmp((const char *)png.bytes + 1, "PNG", 3) == 0) { iconDone(site, @".png", png); return; }
            iconGet([NSString stringWithFormat:@"https://%@/favicon.ico", site], ^(NSData *ico, BOOL gone) {
                if (ico) iconDone(site, @".ico", ico);
                else iconDone(site, lost || gone ? nil : @".none", NSData.data);
            });
        });
    }
}

/// The cache's folder, then a site per line. Each is told of once its file is there.
static void favicons(NSString *text) {
    NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
    if (!iconQueue) { iconQueue = [NSMutableArray array]; iconSites = [NSMutableSet set]; }
    iconDir = lines.firstObject;
    [NSFileManager.defaultManager createDirectoryAtPath:iconDir withIntermediateDirectories:YES attributes:nil error:nil];
    for (NSString *site in [lines subarrayWithRange:NSMakeRange(1, lines.count - 1)]) {
        if ([iconSites containsObject:site]) continue;
        [iconSites addObject:site];
        [iconQueue addObject:site];
    }
    iconNext();
}

// ---- what Blood calls ----

static void perform(int32_t code, NSString *data) {
    NSDictionary *json = [data hasPrefix:@"{"]
        ? [NSJSONSerialization JSONObjectWithData:[data dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : nil;
    switch (code) {
        case OutLog: logLine(data); break;
        case OutReader: if (json) showPage(json); break;
        case OutReaderHide: hideReader(); break;
        case OutImages: if (json) images(json[@"mail"], json[@"urls"]); break;
        case OutSheet: if (json) sheet(json); break;
        case OutPrompt: if (json) prompt(json); break;
        case OutCloseBrowser:
            if ([top() isKindOfClass:SFSafariViewController.class]) [top() dismissViewControllerAnimated:YES completion:nil];
            break;
        case OutHaptic: DrainHaptic(data); break;
        case OutScan: DrainScan(top()); break;
        case OutScanState: if (json) DrainScanState(json); break;
        case OutScanDone: DrainScanDone(); break;
        case OutCodes: if (json) DrainCodes(top(), json); break;
        case OutCodesDone: DrainCodesDone(); break;
        case OutChrome: if (json) DrainShow(json); break;
        case OutScrollBy: DrainScrollBy(data.doubleValue); break;
        case OutFavicons: favicons(data); break;
        case OutIdle: DrainBackgroundIdle(data.length > 0); break;
    }
}

// Never logged: a code's words are the sign-ins.
void DrainScanned(NSString *text) { tell(InScanned, text); }

void drain_ios_call(int32_t code, const uint8_t *p, size_t n) {
    NSString *data = string(p, n);
    if (DrainBackgroundTakes(code, data)) return;
    // With the frame they belong to, not after it.
    if (code == OutStrips) {
        DrainStrips(surfaceView(), data);
        return;
    }
    // Once Blood's event is over: what follows may lay the screen out again.
    dispatch_async(dispatch_get_main_queue(), ^{ perform(code, data); });
}

uint64_t drain_ios_request(const uint8_t *op, size_t on, const uint8_t *args, size_t an) {
    static uint64_t last;
    if (!jobs) jobs = [NSMutableDictionary dictionary];
    uint64_t ident = ++last;
    DrainJob *job = [DrainJob new];
    jobs[@(ident)] = job;
    NSString *what = string(op, on);
    NSArray<NSString *> *all = [string(args, an) componentsSeparatedByString:@"\x1f"];
    NSString *first = all.count > 0 ? all[0] : @"", *second = all.count > 1 ? all[1] : @"";
    if ([what isEqualToString:@"http"]) {
        http(job, first);
    } else if ([what isEqualToString:@"lookup"] || [what isEqualToString:@"store"] || [what isEqualToString:@"clear"]) {
        keychain(job, what, first, second);
    } else if ([what isEqualToString:@"open"]) {
        dispatch_async(dispatch_get_main_queue(), ^{ openTarget(first); });
        [job done:0 out:nil];
    } else if ([what isEqualToString:@"auth"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!authStart(first, second)) authed = @"cancelled";
        });
        [job done:0 out:nil];
    } else if ([what isEqualToString:@"authed"]) {
        [job done:0 out:[authed dataUsingEncoding:NSUTF8StringEncoding]];
        authed = nil;
    } else if ([what isEqualToString:@"unauth"]) {
        ASWebAuthenticationSession *running = auth;
        auth = nil;
        authed = nil;
        awaited = nil;
        dispatch_async(dispatch_get_main_queue(), ^{ [running cancel]; });
        [job done:0 out:nil];
    } else {
        [job done:1 out:nil];
    }
    return ident;
}

int32_t drain_ios_poll(uint64_t ident) {
    DrainJob *job = jobs[@(ident)];
    return job ? job.code : 1;
}

uint64_t drain_ios_len(uint64_t ident) { return jobs[@(ident)].out.length; }

void drain_ios_take(uint64_t ident, uint8_t *out, size_t n) {
    NSData *data = jobs[@(ident)].out;
    memcpy(out, data.bytes, MIN(n, data.length));
}

void drain_ios_drop(uint64_t ident) {
    DrainJob *job = jobs[@(ident)];
    // A write to the Keychain is over already; only requests can be under way.
    job.dropped = YES;
    for (NSURLSessionTask *task in job.tasks) [task cancel];
    [jobs removeObjectForKey:@(ident)];
}

int32_t drain_ios_flag(const uint8_t *name, size_t n) {
    return [NSProcessInfo.processInfo.arguments containsObject:string(name, n)];
}

static void appearance(void) {
    tell(InAppearance, screen.traitCollection.userInterfaceStyle == UIUserInterfaceStyleLight ? @"light" : @"dark");
}

void DrainAttach(UIViewController *controller) {
    screen = controller;
    [controller loadViewIfNeeded];
    for (UIView *view in controller.view.subviews)
        if ([view respondsToSelector:@selector(send:mods:a:b:text:)]) blood = (UIView<DrainSurface> *)view;
    DrainHost(blood);
    appearance();
    [controller registerForTraitChanges:@[ UITraitUserInterfaceStyle.class ]
                            withHandler:^(id<UITraitEnvironment> at, UITraitCollection *before) { appearance(); }];
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillEnterForegroundNotification object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *note) { tell(InForeground, @""); }];
    static nw_path_monitor_t network;
    network = nw_path_monitor_create();
    nw_path_monitor_set_queue(network, dispatch_get_main_queue());
    nw_path_monitor_set_update_handler(network, ^(nw_path_t path) {
        if (nw_path_get_status(path) == nw_path_status_satisfied) tell(InOnline, @"");
    });
    nw_path_monitor_start(network);
    [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) { tick(); }];
}
