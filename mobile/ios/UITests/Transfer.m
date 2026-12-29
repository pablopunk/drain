// Takes over from a made-up desktop, on the simulator: the scanner is fed codes instead of a camera
// (`Scanner.m`) and every request is answered in the app (`Testing.m`).
#import <XCTest/XCTest.h>

@interface Transfer : XCTestCase
@end

@implementation Transfer {
    XCUIApplication *app;
    NSString *dir, *requests;
}

// What the desktop showed for ada@example.org and grace@example.org, made up.
static NSArray<NSString *> *codes(void) { return @[
    @"drain1.vm1vkzslwd7okWGsX5M2KoNNAVfL4LAKMUHFKXQSltY.0.4.eyJjbGllbnRzIjpbeyJpZCI6IjExMTExMS1tYWRldXBkZXNrdG9wLmFwcHMuZ29vZ2xldXNlcmNvbnRlbnQuY29tIiwic2VjcmV0IjoibWFkZXVwLWRlc2t0b3Atc2VjcmV0In1dLCJhY2NvdW50cyI6W3siYWRkcmVzcyI6ImFkYUBleGFtcGxlLm9yZyIsInRva2VuIjoiMS8vbWFkZXVwLWFkYSIsImNsaWVudCI6MH0seyJhZGRyZXNzIjoiZ3Jh",
    @"drain1.vm1vkzslwd7okWGsX5M2KoNNAVfL4LAKMUHFKXQSltY.1.4.Y2VAZXhhbXBsZS5vcmciLCJ0b2tlbiI6IjEvL21hZGV1cC1ncmFjZSIsImNsaWVudCI6MH1dLCJhaSI6dHJ1ZSwibW9kZWwiOiJvcGVuYWkvZ3B0LTYtbHVuYS1kZWNpc2lvbnMiLCJ0aHJlc2hvbGQiOjAuNiwiY2F0ZWdvcmllcyI6W3siaWQiOiJrMSIsIm5hbWUiOiJJbnZvaWNlcyIsImRlc2NyaXB0aW9uIjoiQmlsbHMsIHJlY2VpcHRzIGFu",
    @"drain1.vm1vkzslwd7okWGsX5M2KoNNAVfL4LAKMUHFKXQSltY.2.4.ZCBwYXltZW50IGNvbmZpcm1hdGlvbnMuIn0seyJpZCI6ImsyIiwibmFtZSI6IlRyYXZlbCIsImRlc2NyaXB0aW9uIjoiRmxpZ2h0cywgaG90ZWxzIGFuZCBib29raW5ncy4ifSx7ImlkIjoiazMiLCJuYW1lIjoiTmVlZHMgcmVwbHkiLCJkZXNjcmlwdGlvbiI6IlNvbWVvbmUgaXMgd2FpdGluZyBmb3IgbXkgYW5zd2VyLiJ9XSwia2V5Ijoic2st",
    @"drain1.vm1vkzslwd7okWGsX5M2KoNNAVfL4LAKMUHFKXQSltY.3.4.b3ItdjEtbWFkZXVwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAifQ"
]; }

- (void)setUp {
    self.continueAfterFailure = NO;
    dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    requests = [dir stringByAppendingString:@".requests"];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    app = [XCUIApplication new];
}

/// Starts the app signed out, with nothing kept, and `lines` for the scanner to see.
- (void)launch:(NSArray<NSString *> *)lines env:(NSDictionary *)env {
    [[lines componentsJoinedByString:@"\n"] writeToFile:[dir stringByAppendingPathComponent:@"codes.txt"]
                                              atomically:YES encoding:NSUTF8StringEncoding error:nil];
    NSMutableDictionary *all = [@{ @"DRAIN_SCAN_FEED" : dir, @"DRAIN_NET_STUB" : requests } mutableCopy];
    [all addEntriesFromDictionary:env ?: @{}];
    app.launchEnvironment = all;
    app.launchArguments = @[ @"--wipe" ];
    [app launch];
}

- (XCUIElement *)labelled:(NSString *)label {
    return [[app descendantsMatchingType:XCUIElementTypeAny]
        matchingPredicate:[NSPredicate predicateWithFormat:@"label CONTAINS %@", label]].firstMatch;
}
- (XCUIElement *)waitFor:(NSString *)label {
    XCUIElement *e = [self labelled:label];
    XCTAssert([e waitForExistenceWithTimeout:15], @"no element %@", label);
    return e;
}
- (void)shot:(NSString *)name {
    [NSThread sleepForTimeInterval:1];
    NSString *shots = NSProcessInfo.processInfo.environment[@"SHOTS"];
    [XCUIScreen.mainScreen.screenshot.PNGRepresentation
        writeToFile:[shots stringByAppendingPathComponent:[name stringByAppendingString:@".png"]] atomically:YES];
}

/// The settings screen is behind the gear.
- (void)settings {
    [app.navigationBars.buttons[@"Settings"] tap];
    [self waitFor:@"Scan from desktop"];
}

- (void)importAndCheck {
    [self waitFor:@"Scan from desktop"];
    [self shot:@"20-welcome"];
    [[self labelled:@"Scan from desktop"] tap];
    [self waitFor:@"From your computer"];
    [self waitFor:@"ada@example.org"];
    [self waitFor:@"grace@example.org"];
    [self waitFor:@"3 AI categories, OpenRouter key"];
    [self shot:@"22-confirm"];
    [app.buttons[@"Import"] tap];
    [self waitFor:@"Inbox zero"];
    [self shot:@"23-imported"];
    // Each account was refreshed with the desktop's client, not this app's.
    NSString *asked = [NSString stringWithContentsOfFile:requests encoding:NSUTF8StringEncoding error:nil];
    NSArray *clients = [[asked stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet] componentsSeparatedByString:@"\n"];
    XCTAssertGreaterThanOrEqual(clients.count, 2u);
    for (NSString *client in clients) XCTAssertEqualObjects(client, @"111111-madeupdesktop.apps.googleusercontent.com");
    [self settings];
    [self waitFor:@"ada@example.org"];
    [self waitFor:@"grace@example.org"];
    [self waitFor:@"Needs reply"];
    [self shot:@"24-accounts"];
}

- (void)testScanFromDesktop {
    // Out of order, as a camera meets them.
    [self launch:[[codes() reverseObjectEnumerator] allObjects] env:nil];
    [self importAndCheck];
    // Again: both are here already, and stay as they are.
    [[self labelled:@"Scan from desktop"] tap];
    [self waitFor:@"ada@example.org (already here)"];
    [self shot:@"25-again"];
    [app.buttons[@"Import"] tap];
    [self waitFor:@"already up to date"];
}

- (void)testProgressAndGarbage {
    // All but one part, and things that are no part at all.
    NSMutableArray *some = [codes() mutableCopy];
    [some removeLastObject];
    [some addObject:@"https://example.org"];
    [self launch:some env:nil];
    [self waitFor:@"Scan from desktop"];
    [[self labelled:@"Scan from desktop"] tap];
    [self waitFor:[NSString stringWithFormat:@"%lu of %lu", (unsigned long)codes().count - 1, (unsigned long)codes().count]];
    [self waitFor:@"Not a drain code"];
    [self shot:@"21-scanning"];
    XCTAssertFalse([self labelled:@"From your computer"].exists);
    [app.buttons[@"Close"] tap];
    [self waitFor:@"Sign in with Google"];
}

- (void)testCameraDenied {
    [self launch:@[] env:@{ @"DRAIN_SCAN_DENIED" : @"1" }];
    [self waitFor:@"Scan from desktop"];
    [[self labelled:@"Scan from desktop"] tap];
    [self waitFor:@"drain can't use the camera"];
    [self waitFor:@"Open Settings"];
    [self shot:@"26-denied"];
    [app.buttons[@"Close"] tap];
}

// Google takes neither imported account: each is named, and can be signed in again or removed.
- (void)testRefusedAccounts {
    [self launch:codes() env:@{ @"DRAIN_NET_REFUSE" : @"ada grace" }];
    [self waitFor:@"Scan from desktop"];
    [[self labelled:@"Scan from desktop"] tap];
    [self waitFor:@"From your computer"];
    [app.buttons[@"Import"] tap];
    [self waitFor:@"needs signing in again"];
    [self waitFor:@"Sign in again"];
    [self shot:@"29-refused"];
    [app.buttons[@"Remove"] tap];
    [self waitFor:@"needs signing in again"];
    [app.buttons[@"Remove"] tap];
    [self waitFor:@"Sign in with Google"];
    XCTAssertFalse(app.buttons[@"Remove"].exists);
}

// One of two is refused: the other one's mail is there, and the settings say which.
- (void)testOneRefusedAccount {
    [self launch:codes() env:@{ @"DRAIN_NET_REFUSE" : @"grace" }];
    [self waitFor:@"Scan from desktop"];
    [[self labelled:@"Scan from desktop"] tap];
    [self waitFor:@"From your computer"];
    [app.buttons[@"Import"] tap];
    [self waitFor:@"Inbox zero"];
    [self settings];
    [self waitFor:@"refused by Google"];
    [self waitFor:@"Sign in again"];
    [self shot:@"30-one-refused"];
    [[self labelled:@"Remove"] tap];
    [[self labelled:@"Sign out"] tap];
    XCTAssert([[self labelled:@"refused by Google"] waitForNonExistenceWithTimeout:8]);
    [self waitFor:@"ada@example.org"];
}

// Without a network the first load offers to try again, and does by itself on coming back.
- (void)testLoadFailsAndIsRetried {
    NSString *down = [dir stringByAppendingPathComponent:@"down"];
    [NSData.data writeToFile:down atomically:YES];
    [self launch:codes() env:@{ @"DRAIN_NET_FAIL" : down }];
    [self waitFor:@"Scan from desktop"];
    [[self labelled:@"Scan from desktop"] tap];
    [self waitFor:@"From your computer"];
    [app.buttons[@"Import"] tap];
    [self waitFor:@"Couldn't load the inbox"];
    XCTAssertFalse(app.activityIndicators.firstMatch.exists);
    [self shot:@"32-load-failed"];
    [app.buttons[@"Try again"] tap];
    // The words are there from before: give the retry time to fail while the network is still gone.
    [NSThread sleepForTimeInterval:2];
    [self waitFor:@"Couldn't load the inbox"];
    [NSFileManager.defaultManager removeItemAtPath:down error:nil];
    [app.buttons[@"Try again"] tap];
    [self waitFor:@"Inbox zero"];

    // With the list up, a sync that fails is only mentioned.
    [NSData.data writeToFile:down atomically:YES];
    [XCUIDevice.sharedDevice pressButton:XCUIDeviceButtonHome];
    [app activate];
    [self waitFor:@"couldn't sync · try again"];
    XCTAssertFalse(app.alerts.firstMatch.exists);
    [self shot:@"33-sync-failed"];
    [NSFileManager.defaultManager removeItemAtPath:down error:nil];
    [XCUIDevice.sharedDevice pressButton:XCUIDeviceButtonHome];
    [app activate];
    [self waitFor:@"Inbox zero"];
    XCTAssert([[self labelled:@"couldn't sync"] waitForNonExistenceWithTimeout:8]);
}

// With pictures of the desktop's codes (DRAIN_IOS_FEED), read by CoreImage.
- (void)testScanPictures {
    NSString *pictures = NSProcessInfo.processInfo.environment[@"FEED"];
    XCTSkipUnless(pictures.length > 0);
    [self launch:@[] env:@{ @"DRAIN_SCAN_FEED" : pictures }];
    [self importAndCheck];
}
@end
