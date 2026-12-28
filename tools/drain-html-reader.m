/* Render untrusted email HTML without creating a visible window: the macOS reader.
 *
 * The same protocol as drain-html-reader.c (WebKitGTK):
 *   drain-html-reader MODE SCHEME BACKGROUND TEXT ACCENT MUTED < email.html
 * prints `drain-reader 2`, `link URL` and `rect X Y W H` lines, `image URL` for each remote image
 * it did without (and `trackers N`, `failed N`), `png`, and the base64 picture.
 * Scripts in the email never run and rendering fetches nothing; see drain-images.h for how images
 * the user asked for are had and given to it, and drain-text.h for the `text` lines. */
#include "drain-images.h"
#include "drain-text.h"
#import <Cocoa/Cocoa.h>
#import <Network/Network.h>
#import <WebKit/WebKit.h>

static const CGFloat WIDTH = 680, MIN_HEIGHT = 200, MAX_HEIGHT = 16000;
static const NSUInteger MAX_EMAIL = 8388608;
static NSURL *rulesDirectory;

/* Where the links are, for drain to lay over the picture. The same script as
 * drain-html-reader.c's. */
static NSString *const LINKS =
    @"(function () {\n"
     "  var D = Document.prototype, E = Element.prototype;\n"
     "  var all = function (from, of, what) { return Array.prototype.slice.call(of.querySelectorAll.call(from, what)); };\n"
     "  var found = all(document, D, 'a[href]');\n"
     "  var out = 'drain-reader 2\\n', links = 0, rects = 0;\n"
     "  for (var i = 0; i < found.length && links < 200 && rects < 500; i++) {\n"
     "    var a = found[i];\n"
     "    if (!(a instanceof HTMLAnchorElement)) continue;\n"
     "    var url = a.href;\n"
     "    if (url.length > 2048 || !/^(https?:\\/\\/[^\\/?#@\\\\]+([\\/?#]|$)|mailto:.)/i.test(url) || /[^\\x21-\\x7e]/.test(url)) continue;\n"
     "    if (getComputedStyle(a).visibility !== 'visible') continue;\n"
     "    var boxes = [];\n"
     "    [a].concat(all(a, E, '*').slice(0, 50)).forEach(function (e) {\n"
     "      Array.prototype.forEach.call(E.getClientRects.call(e), function (r) {\n"
     "        var x = Math.max(0, Math.floor(r.left * drainScale)), y = Math.max(0, Math.floor(r.top * drainScale));\n"
     "        var right = Math.min(680, Math.ceil(r.right * drainScale)), bottom = Math.min(16000, Math.ceil(r.bottom * drainScale));\n"
     "        if (right - x < 3 || bottom - y < 3) return;\n"
     "        var covers = function (p, q) { return p[0] <= q[0] && p[1] <= q[1] && p[2] >= q[2] && p[3] >= q[3]; };\n"
     "        var box = [x, y, right, bottom];\n"
     "        if (boxes.some(function (o) { return covers(o, box); })) return;\n"
     "        boxes = boxes.filter(function (o) { return !covers(box, o); });\n"
     "        boxes.push(box);\n"
     "      });\n"
     "    });\n"
     "    boxes = boxes.slice(0, 500 - rects);\n"
     "    if (!boxes.length) continue;\n"
     "    links++;\n"
     "    rects += boxes.length;\n"
     "    out += 'link ' + url + '\\n';\n"
     "    boxes.forEach(function (b) { out += 'rect ' + b[0] + ' ' + b[1] + ' ' + (b[2] - b[0]) + ' ' + (b[3] - b[1]) + '\\n'; });\n"
     "  }\n"
     "  return out + 'png\\n';\n"
     "})()\n";

/* drain's own scripts run in a world apart, so nothing in the email can stand in for what they
 * call. The email's scripts never run at all. */
static WKContentWorld *world(void) {
    /* Kept: a world let go of between two scripts comes back without what the first one set. */
    static WKContentWorld *kept;
    if (!kept) kept = [WKContentWorld worldWithName:@"drain"];
    return kept;
}

static void finish(int status) {
    if (rulesDirectory) [NSFileManager.defaultManager removeItemAtURL:rulesDirectory error:nil];
    fflush(stdout);
    _exit(status);
}

/* `rgb(r,g,b)`, the only form drain passes, rebuilt from numbers so nothing reaches the CSS as is. */
static NSString *color(const char *text) {
    int r, g, b, used = 0;
    if (sscanf(text, "rgb(%3d,%3d,%3d)%n", &r, &g, &b, &used) != 3 || used == 0 || text[used] != 0) return nil;
    if (r < 0 || r > 255 || g < 0 || g > 255 || b < 0 || b > 255) return nil;
    return [NSString stringWithFormat:@"rgb(%d,%d,%d)", r, g, b];
}

@interface Reader : NSObject <WKNavigationDelegate>
@property(nonatomic) WKWebView *view;
@property(nonatomic) NSWindow *window;
@property(nonatomic) BOOL theme;
@property(nonatomic) BOOL navigated;
@property(nonatomic) NSString *header;
@property(nonatomic) NSString *supplied;
@property(nonatomic) NSString *wanted;
@end

@implementation Reader
- (void)webView:(WKWebView *)view decidePolicyForNavigationAction:(WKNavigationAction *)action decisionHandler:(void (^)(WKNavigationActionPolicy))decide {
    (void)view;
    /* The document handed to the view, and nothing after it: no refresh, no frame, no link. */
    BOOL first = !self.navigated && action.targetFrame.isMainFrame && [action.request.URL.absoluteString isEqualToString:@"about:blank"];
    if (first) self.navigated = YES;
    decide(first ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}
- (void)webView:(WKWebView *)view didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error { (void)view; (void)navigation; (void)error; finish(1); }
- (void)webView:(WKWebView *)view didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error { (void)view; (void)navigation; (void)error; finish(1); }
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)view { (void)view; finish(1); }

- (void)webView:(WKWebView *)view didFinishNavigation:(WKNavigation *)navigation {
    (void)navigation;
    [view callAsyncJavaScript:[NSString stringWithUTF8String:DI_PREPARE] arguments:@{@"lines": self.supplied}
                      inFrame:nil inContentWorld:world() completionHandler:^(id value, NSError *error) {
        if (error || ![value isKindOfClass:NSString.class]) finish(1);
        static char wanted[500000];
        di_report([value UTF8String], wanted, sizeof wanted);
        self.wanted = [NSString stringWithUTF8String:wanted];
        [self measure:view];
    }];
}

- (void)measure:(WKWebView *)view {
    /* The app's own script, which runs although the email's can't. An `!important` in a style
     * attribute would beat the theme, so in theme mode those are dropped. Then the height. */
    NSString *script = [NSString stringWithFormat:
        @"%s; (function () {"
         "  if (%d) Document.prototype.querySelectorAll.call(document, '[style]').forEach(function (e) {"
         "    ['color','background-color','background-image','border-top-color','border-right-color',"
         "     'border-bottom-color','border-left-color','text-shadow','box-shadow'].forEach(function (p) {"
         "      if (e.style.getPropertyPriority(p) === 'important') e.style.removeProperty(p);"
         "    });"
         "  });"
         "  var root = Object.getOwnPropertyDescriptor(Document.prototype, 'documentElement').get.call(document);"
         "  return Math.ceil(root.scrollHeight);"
         "})()", DT_FIT, self.theme ? 1 : 0];
    [view evaluateJavaScript:script inFrame:nil inContentWorld:world() completionHandler:^(id value, NSError *error) {
        if (error || ![value isKindOfClass:NSNumber.class]) finish(1);
        CGFloat height = MIN(MAX([value doubleValue], MIN_HEIGHT), MAX_HEIGHT);
        [self.window setContentSize:NSMakeSize(WIDTH, height)];
        self.view.frame = NSMakeRect(0, 0, WIDTH, height);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [self links:height]; });
    }];
}

/* Read after the last change of size, so the rectangles are those of the picture. */
- (void)links:(CGFloat)height {
    NSString *script = [NSString stringWithFormat:@"(%@).slice(0, -4) + %s + 'png\\n'", LINKS, DT_TEXT];
    [self.view evaluateJavaScript:script inFrame:nil inContentWorld:world() completionHandler:^(id value, NSError *error) {
        if (error || ![value isKindOfClass:NSString.class] || [value lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > DT_MAX_HEADER) finish(1);
        self.header = value;
        [self snapshot:height];
    }];
}

- (void)snapshot:(CGFloat)height {
    WKSnapshotConfiguration *configuration = [WKSnapshotConfiguration new];
    configuration.rect = NSMakeRect(0, 0, WIDTH, height);
    configuration.afterScreenUpdates = YES;
    [self.view takeSnapshotWithConfiguration:configuration completionHandler:^(NSImage *image, NSError *error) {
        CGImageRef taken = image && !error ? [image CGImageForProposedRect:NULL context:nil hints:nil] : NULL;
        if (!taken) finish(1);
        /* Twice the size on a sharp screen, while the picture stays within what drain accepts. */
        size_t scale = CGImageGetWidth(taken) >= 2 * (size_t)WIDTH && WIDTH * height * 4 <= 16000000 && height * 2 <= 16384 ? 2 : 1;
        size_t width = (size_t)WIDTH * scale, rows = (size_t)height * scale;
        CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef context = CGBitmapContextCreate(NULL, width, rows, 8, 0, srgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        if (!context) finish(1);
        CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
        CGContextDrawImage(context, CGRectMake(0, 0, width, rows), taken);
        CGImageRef drawn = CGBitmapContextCreateImage(context);
        NSMutableData *png = [NSMutableData data];
        CGImageDestinationRef destination = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)png, CFSTR("public.png"), 1, NULL);
        if (!drawn || !destination) finish(1);
        CGImageDestinationAddImage(destination, drawn, NULL);
        if (!CGImageDestinationFinalize(destination)) finish(1);
        NSData *encoded = [png base64EncodedDataWithOptions:0];
        /* drain's lines go between the links and the picture. */
        NSString *header = [NSString stringWithFormat:@"%@%@png\n", [self.header substringToIndex:[self.header length] - 4], self.wanted];
        finish(fputs(header.UTF8String, stdout) >= 0 && fwrite(encoded.bytes, 1, encoded.length, stdout) == encoded.length && fflush(stdout) == 0 ? 0 : 1);
    }];
}
@end

/* The email behind a policy and drain's style, both ahead of anything it says. The style is in the
 * first cascade layer, so its `!important` rules beat the email's, however specific. */
static NSString *document(NSString *email, BOOL theme, NSString *scheme, NSString *background, NSString *text, NSString *accent, NSString *muted) {
    NSMutableString *css = [NSMutableString stringWithString:
        @"html{min-width:0 !important;min-height:0 !important;max-height:16000px !important;overflow:hidden !important}"
         "body{position:relative !important;min-width:0 !important;min-height:0 !important;max-height:16000px !important;overflow:clip !important;overflow-wrap:break-word}img{max-width:100% !important;height:auto}"];
    if (theme) {
        [css appendFormat:
            @":root{color-scheme:%@ !important;background:%@ !important}"
             "body,body *{color:%@ !important;background-color:transparent !important;background-image:none !important;"
             "border-color:%@ !important;text-shadow:none !important;box-shadow:none !important}"
             "body a,body a *{color:%@ !important}",
            scheme, background, text, muted, accent];
    }
    /* `link` elements can open connections that a policy does not cover, and none could load. */
    NSString *body = [email stringByReplacingOccurrencesOfString:@"<link" withString:@"<nolink"
                                                         options:NSCaseInsensitiveSearch range:NSMakeRange(0, email.length)];
    return [NSString stringWithFormat:
        @"<!DOCTYPE html><meta charset=\"utf-8\">"
         "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'; form-action 'none'; frame-src 'none'\">"
         "<meta http-equiv=\"x-dns-prefetch-control\" content=\"off\">"
         "<style>@layer drain{%@}</style>%@", css, body];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 2 && strcmp(argv[1], "images") == 0) di_main();
        if (argc != 7) return 2;
        BOOL theme = strcmp(argv[1], "original") != 0;
        NSString *scheme = strcmp(argv[2], "light") == 0 ? @"light" : @"dark";
        NSString *background = color(argv[3]), *text = color(argv[4]), *accent = color(argv[5]), *muted = color(argv[6]);
        if (!background || !text || !accent || !muted) return 2;

        NSMutableData *input = [NSMutableData data];
        char buffer[8192];
        size_t n;
        while ((n = fread(buffer, 1, sizeof buffer, stdin))) {
            [input appendBytes:buffer length:n];
            if (input.length > MAX_EMAIL + DI_MAX_MAP) return 1;
        }
        /* The mail, then perhaps a NUL and the images for it. */
        const char *bytes = input.bytes, *nul = memchr(bytes, 0, input.length);
        NSUInteger mail = nul ? (NSUInteger)(nul - bytes) : input.length, map = nul ? input.length - mail - 1 : 0;
        if (ferror(stdin) || mail > MAX_EMAIL) return 1;
        NSString *email = [[NSString alloc] initWithBytes:bytes length:mail encoding:NSUTF8StringEncoding];
        NSString *supplied = @"";
        if (map) {
            if (memchr(nul + 1, 0, map) || !di_valid_map(nul + 1, map)) return 1;
            supplied = [[NSString alloc] initWithBytes:nul + 1 length:map encoding:NSUTF8StringEncoding];
        }
        if (!email || !supplied) return 1;

        /* No Dock icon, no menu, never in front. */
        NSApplication *app = NSApplication.sharedApplication;
        app.activationPolicy = NSApplicationActivationPolicyProhibited;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ finish(1); });

        WKWebViewConfiguration *configuration = [WKWebViewConfiguration new];
        WKWebsiteDataStore *data = [WKWebsiteDataStore nonPersistentDataStore];
        /* Anything that still tried the network would reach a proxy that isn't there. */
        nw_proxy_config_t nowhere = nw_proxy_config_create_http_connect(nw_endpoint_create_host("127.0.0.1", "9"), NULL);
        data.proxyConfigurations = @[ nowhere ];
        configuration.websiteDataStore = data;
        configuration.defaultWebpagePreferences.allowsContentJavaScript = NO;
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = NO;
        configuration.preferences.inactiveSchedulingPolicy = WKInactiveSchedulingPolicyNone;
        configuration.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeAll;
        configuration.allowsAirPlayForMediaPlayback = NO;

        Reader *reader = [Reader new];
        reader.theme = theme;
        reader.supplied = supplied;
        NSString *page = document(email, theme, scheme, background, text, accent, muted);

        rulesDirectory = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"drain-reader-%@", NSUUID.UUID.UUIDString]] isDirectory:YES];
        if (![NSFileManager.defaultManager createDirectoryAtURL:rulesDirectory withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions: @0700} error:nil]) return 1;
        /* Block every load but what is inside the document. Without the rules, render nothing. */
        NSString *rules = @"[{\"trigger\":{\"url-filter\":\".*\"},\"action\":{\"type\":\"block\"}},"
                           "{\"trigger\":{\"url-filter\":\"^data:\"},\"action\":{\"type\":\"ignore-previous-rules\"}},"
                           "{\"trigger\":{\"url-filter\":\"^about:\"},\"action\":{\"type\":\"ignore-previous-rules\"}}]";
        [[WKContentRuleListStore storeWithURL:rulesDirectory] compileContentRuleListForIdentifier:@"drain" encodedContentRuleList:rules
                                                                               completionHandler:^(WKContentRuleList *list, NSError *error) {
            if (!list || error) finish(1);
            [configuration.userContentController addContentRuleList:list];
            NSRect frame = NSMakeRect(0, 0, WIDTH, MIN_HEIGHT);
            reader.view = [[WKWebView alloc] initWithFrame:frame configuration:configuration];
            reader.view.navigationDelegate = reader;
            /* A window far off the screen, so the view is laid out and drawn without being seen. */
            reader.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(-20000, -20000, WIDTH, MIN_HEIGHT)
                                                        styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
            reader.window.releasedWhenClosed = NO;
            reader.window.contentView = reader.view;
            [reader.window orderBack:nil];
            [reader.view loadHTMLString:page baseURL:nil];
        }];
        [app run];
    }
    return 1;
}
