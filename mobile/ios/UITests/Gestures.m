// Touches the app as a finger would, since `simctl` can't, on the made-up inbox (`--fake`). A PNG of
// each step goes to $SHOTS; what drain made of the gestures is in its Documents/drain.log.
#import <XCTest/XCTest.h>

@interface Gestures : XCTestCase
@end

@implementation Gestures {
    XCUIApplication *app;
}

- (void)setUp {
    self.continueAfterFailure = NO;
    app = [XCUIApplication new];
    app.launchArguments = @[ @"--fake" ];
    [app launch];
    [self waitFor:@"Ada Moreno"];
}

- (XCUIElement *)labelled:(NSString *)label {
    return [[app descendantsMatchingType:XCUIElementTypeAny]
        matchingPredicate:[NSPredicate predicateWithFormat:@"label CONTAINS %@", label]].firstMatch;
}
- (XCUIElement *)waitFor:(NSString *)label {
    XCUIElement *e = [self labelled:label];
    XCTAssert([e waitForExistenceWithTimeout:8], @"no element %@", label);
    return e;
}
- (void)gone:(NSString *)label {
    XCTAssert([[self labelled:label] waitForNonExistenceWithTimeout:5], @"still there: %@", label);
}
- (void)tapLabel:(NSString *)label { [[self waitFor:label] tap]; }

- (XCUICoordinate *)x:(CGFloat)x y:(CGFloat)y {
    return [[app coordinateWithNormalizedOffset:CGVectorMake(0, 0)] coordinateWithOffset:CGVectorMake(x, y)];
}
/// The height of the row that shows `label`.
- (CGFloat)row:(NSString *)label { return CGRectGetMidY([self waitFor:label].frame); }

- (void)drag:(NSString *)from to:(NSString *)to x:(CGFloat)x0 x:(CGFloat)x1 hold:(NSTimeInterval)hold {
    [[self x:x0 y:[self row:from]] pressForDuration:0.05 thenDragToCoordinate:[self x:x1 y:[self row:to]]
                                      withVelocity:200 thenHoldForDuration:hold];
}

- (void)shot:(NSString *)name {
    [NSThread sleepForTimeInterval:1];
    NSString *dir = NSProcessInfo.processInfo.environment[@"SHOTS"];
    [XCUIScreen.mainScreen.screenshot.PNGRepresentation
        writeToFile:[dir stringByAppendingPathComponent:[name stringByAppendingString:@".png"]] atomically:YES];
}

- (void)testSwipeRightArchives {
    [self shot:@"01-inbox"];
    [self drag:@"Parcelbox" to:@"Parcelbox" x:40 x:360 hold:2.5];
    [self gone:@"Parcelbox"];
    [self shot:@"02-archived"];
    [self tapLabel:@"undo"];
    [self waitFor:@"Parcelbox"];
}

- (void)testSwipeSeveralRows {
    [self drag:@"Parcelbox" to:@"Jonas Ek" x:40 x:360 hold:2.5];
    [self gone:@"Parcelbox"];
    [self gone:@"GitHub"];
    [self gone:@"Jonas Ek"];
    [self shot:@"03-archived-3"];
    [self tapLabel:@"undo"];
    [self waitFor:@"GitHub"];
}

- (void)testSwipeLeftIsLater {
    [self drag:@"Parcelbox" to:@"GitHub" x:360 x:40 hold:2.5];
    [self waitFor:@"Later"];
    [self shot:@"04-later"];
    [self tapLabel:@"Later"];
    [self waitFor:@"Parcelbox"];
    [self shot:@"05-later-tab"];
}

- (void)testSelectAndArchive {
    [[self x:200 y:[self row:@"Parcelbox"]] pressForDuration:1.0];
    [self waitFor:@"1 selected"];
    [self tapLabel:@"Jonas Ek"];
    [self waitFor:@"2 selected"];
    [self shot:@"06-selected"];
    [self tapLabel:@"archive"];
    [self gone:@"Parcelbox"];
    [self gone:@"Jonas Ek"];
    [self shot:@"07-selection-archived"];
}

- (void)testReader {
    [self tapLabel:@"Ada Moreno"];
    [self waitFor:@"‹ All"];
    [NSThread sleepForTimeInterval:2];
    [self shot:@"08-reader"];
    XCUIElement *page = app.webViews.firstMatch;
    XCTAssert([page waitForExistenceWithTimeout:8], @"no web view");
    [page swipeLeft];
    [self waitFor:@"2 of"];
    [NSThread sleepForTimeInterval:2];
    [self shot:@"09-reader-next"];
    [self tapLabel:@"‹ All"];
    [self waitFor:@"Ada Moreno"];
}

- (void)testSearch {
    [self tapLabel:@"⌕"];
    XCTAssert([app.keyboards.firstMatch waitForExistenceWithTimeout:8], @"no keyboard");
    // A new simulator's keyboard introduces itself first.
    XCUIElement *intro = app.buttons[@"Continue"];
    if ([intro waitForExistenceWithTimeout:2]) [intro tap];
    // The field UIKit types into is hidden, so the keys are tapped.
    for (NSString *key in @[ @"l", @"u", @"n", @"c", @"h" ]) {
        XCUIElement *k = app.keys[key].exists ? app.keys[key] : app.keys[key.uppercaseString];
        [k tap];
    }
    [self shot:@"10-search-typing"];
    [app.buttons[@"Done"] tap];
    [self waitFor:@"Ada Moreno"];
    [self gone:@"Parcelbox"];
    [self shot:@"11-search"];
    [self tapLabel:@"✕"];
    [self waitFor:@"Ada Moreno"];
}

- (void)testSettings {
    [self tapLabel:@"drain"];
    [self waitFor:@"ACCOUNTS"];
    [self shot:@"12-settings"];
    [self tapLabel:@"done"];
    [self waitFor:@"Ada Moreno"];
}

// Run by hand (`TEST_RUNNER_SIGNIN=1`): signed out, as far as Google's page, and no further.
- (void)testSignInReachesGoogle {
    XCTSkipUnless(NSProcessInfo.processInfo.environment[@"SIGNIN"] != nil);
    app.launchArguments = @[];
    [app launch];
    [self shot:@"15-welcome"];
    [self tapLabel:@"Sign in with Google"];
    XCUIApplication *system = [[XCUIApplication alloc] initWithBundleIdentifier:@"com.apple.springboard"];
    XCUIElement *allow = system.buttons[@"Continue"];
    XCTAssert([allow waitForExistenceWithTimeout:8], @"no sign-in alert");
    [self shot:@"16-signin-alert"];
    [allow tap];
    [NSThread sleepForTimeInterval:8];
    [self shot:@"17-google"];
}
@end
