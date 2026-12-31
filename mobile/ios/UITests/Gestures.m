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

- (XCUIElement *)tab:(NSString *)name {
    return [app.scrollViews.buttons matchingPredicate:[NSPredicate predicateWithFormat:@"label BEGINSWITH %@", name]].firstMatch;
}
- (void)relaunch:(NSArray<NSString *> *)more {
    app.launchArguments = [@[ @"--fake" ] arrayByAddingObjectsFromArray:more];
    [app launch];
    [self waitFor:@"Ada Moreno"];
}
/// The bar's screenshots, at the usual text size and a large one.
- (void)tabs:(NSString *)flag name:(NSString *)name {
    [self relaunch:@[ flag, @"-UIPreferredContentSizeCategoryName", @"UICTContentSizeCategoryAccessibilityL" ]];
    XCTAssert([[self tab:@"All"] waitForExistenceWithTimeout:5]);
    [self shot:[name stringByAppendingString:@"-large"]];
    [self relaunch:@[ flag ]];
    XCTAssert([[self tab:@"All"] waitForExistenceWithTimeout:5]);
    [self shot:name];
}

- (void)testTwoTabsShareTheWidth {
    [self drag:@"Parcelbox" to:@"GitHub" x:360 x:40 hold:2.5];
    XCTAssert([[self tab:@"Later"] waitForExistenceWithTimeout:5]);
    CGRect all = [self tab:@"All"].frame, later = [self tab:@"Later"].frame;
    XCTAssertEqualWithAccuracy(all.size.width, later.size.width, 1);
    XCTAssertEqualWithAccuracy(CGRectGetMaxX(later), app.frame.size.width - 18, 2);
    [self shot:@"22-tabs-2"];
}

- (void)testFiveTabs { [self tabs:@"--tabs5" name:@"23-tabs-5"]; }

- (void)testTwelveTabsScroll {
    [self tabs:@"--tabs12" name:@"24-tabs-12"];
    CGFloat width = app.frame.size.width;
    // The long name is whole, at its own width, and another tab is cut by the screen's edge.
    XCTAssert([self tab:@"Receipts and invoices"].frame.size.width > 150);
    BOOL peeks = NO;
    for (XCUIElement *b in app.scrollViews.buttons.allElementsBoundByIndex)
        if (CGRectGetMinX(b.frame) < width - 20 && CGRectGetMaxX(b.frame) > width + 10) peeks = YES;
    XCTAssert(peeks, @"nothing shows there is more");
    CGFloat y = CGRectGetMidY([self tab:@"All"].frame);
    // A drag along the bar scrolls it, and neither archives nor moves the list.
    CGFloat ada = [self row:@"Ada Moreno"];
    for (int i = 0; i < 4; i++)
        [[self x:360 y:y] pressForDuration:0.01 thenDragToCoordinate:[self x:40 y:y]
                              withVelocity:XCUIGestureVelocityFast thenHoldForDuration:0];
    [NSThread sleepForTimeInterval:1.5];
    XCUIElement *last = [self tab:@"Security alerts"];
    XCTAssert(CGRectGetMaxX(last.frame) <= width, @"the end is not reached");
    XCTAssertEqualWithAccuracy([self row:@"Ada Moreno"], ada, 1);
    [self shot:@"25-tabs-end"];
    [last tap];
    XCTAssert([[self tab:@"Security alerts"] waitForExistenceWithTimeout:5]);
    [NSThread sleepForTimeInterval:1];
    XCTAssert([self tab:@"Security alerts"].isSelected);
    // Where the bar is stays when the counts change.
    CGFloat x = CGRectGetMinX([self tab:@"Security alerts"].frame);
    XCUIElement *row = [self labelled:@"Ada Moreno"];
    if (row.exists) {
        [self drag:@"Ada Moreno" to:@"Ada Moreno" x:40 x:360 hold:2];
        [NSThread sleepForTimeInterval:1];
        XCTAssertEqualWithAccuracy(CGRectGetMinX([self tab:@"Security alerts"].frame), x, 2);
    }
    [self shot:@"26-tabs-selected"];
}

- (void)testSwipeRightArchives {
    [self shot:@"01-inbox"];
    [self drag:@"Parcelbox" to:@"Parcelbox" x:40 x:360 hold:2.5];
    [self gone:@"Parcelbox"];
    [self shot:@"02-archived"];
    [self tapLabel:@"Undo"];
    [self waitFor:@"Parcelbox"];
    [self gone:@"selected"];
}

- (void)testSwipeSeveralRows {
    [self drag:@"Parcelbox" to:@"Jonas Ek" x:40 x:360 hold:2.5];
    [self gone:@"Parcelbox"];
    [self gone:@"GitHub"];
    [self gone:@"Jonas Ek"];
    [self shot:@"03-archived-3"];
    [self tapLabel:@"Undo"];
    [self waitFor:@"GitHub"];
    [self gone:@"selected"];
}

- (void)testSwipeLeftIsLater {
    [self drag:@"Parcelbox" to:@"GitHub" x:360 x:40 hold:2.5];
    [self waitFor:@"Later"];
    [self shot:@"04-later"];
    [[self tab:@"Later"] tap];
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
    // What an undo brings back is not selected.
    [self tapLabel:@"Undo"];
    [self waitFor:@"Parcelbox"];
    [self waitFor:@"Jonas Ek"];
    [self gone:@"selected"];
}

- (void)testReader {
    [self tapLabel:@"Ada Moreno"];
    [self waitFor:@"1 of"];
    [NSThread sleepForTimeInterval:2];
    [self shot:@"08-reader"];
    XCUIElement *page = app.webViews.firstMatch;
    XCTAssert([page waitForExistenceWithTimeout:8], @"no web view");
    [page swipeLeft];
    [self waitFor:@"2 of"];
    [NSThread sleepForTimeInterval:2];
    [self shot:@"09-reader-next"];
    // Back, by the swipe from the left edge.
    [[self x:1 y:400] pressForDuration:0.05 thenDragToCoordinate:[self x:380 y:400]];
    [self gone:@"2 of"];
    [self waitFor:@"Ada Moreno"];
    [self shot:@"09-back"];
    // It opens again, so Blood heard that it was closed.
    [self tapLabel:@"Ada Moreno"];
    [self waitFor:@"1 of"];
    [[app.navigationBars.buttons elementBoundByIndex:0] tap];
    [self gone:@"1 of"];
}

// A mail left open is read, without a word; marked unread by hand, it stays so.
- (void)testOpenMailIsRead {
    [self tapLabel:@"Ada Moreno"];
    XCUIElement *read = app.toolbars.buttons[@"read"], *unread = app.toolbars.buttons[@"unread"];
    XCTAssert([read waitForExistenceWithTimeout:5], @"opened as read");
    XCTAssert([unread waitForExistenceWithTimeout:8], @"still unread");
    XCTAssert(![self labelled:@"Changed 1"].exists, @"a toast");
    [self shot:@"29-read-on-open"];
    [unread tap];
    XCTAssert([read waitForExistenceWithTimeout:3]);
    [NSThread sleepForTimeInterval:4];
    XCTAssert(read.exists, @"read again while still open");
}

// What the mail is about goes up with it, and the toolbar stays.
- (void)testReaderHeaderScrolls {
    [self tapLabel:@"Ada Moreno"];
    [self waitFor:@"1 of"];
    XCUIElement *from = [self waitFor:@"Ada Moreno · "];
    XCUIElement *page = app.webViews.firstMatch;
    XCTAssert([page waitForExistenceWithTimeout:8], @"no web view");
    [NSThread sleepForTimeInterval:2];
    CGFloat before = from.frame.origin.y;
    [[self x:200 y:650] pressForDuration:0.01 thenDragToCoordinate:[self x:200 y:250]
                            withVelocity:XCUIGestureVelocityFast thenHoldForDuration:0];
    [NSThread sleepForTimeInterval:2];
    XCTAssert(!from.exists || !from.hittable || from.frame.origin.y < before - 200, @"the header stayed");
    XCTAssert(app.toolbars.buttons[@"archive"].exists);
    [self shot:@"27-reader-scrolled"];
    for (int i = 0; i < 4; i++) [page swipeDown];
    [NSThread sleepForTimeInterval:2];
    XCTAssertEqualWithAccuracy(from.frame.origin.y, before, 2);
    // Swiped right, it is archived.
    [page swipeRight];
    [self waitFor:@"rchived"];
    [NSThread sleepForTimeInterval:2];
    [self shot:@"28-reader-archived"];
}

- (void)testSearch {
    [app.buttons[@"Search"].firstMatch tap];
    XCTAssert([app.keyboards.firstMatch waitForExistenceWithTimeout:8], @"no keyboard");
    // A new simulator's keyboard introduces itself first.
    XCUIElement *intro = app.buttons[@"Continue"];
    if ([intro waitForExistenceWithTimeout:2]) [intro tap];
    [app.searchFields.firstMatch typeText:@"lunch"];
    [self shot:@"10-search-typing"];
    [app.searchFields.firstMatch typeText:@"\n"];
    [self waitFor:@"Ada Moreno"];
    [self gone:@"Parcelbox"];
    [self shot:@"11-search"];
    [self newsIsWhole];
    // Another search from the same field, without closing the first.
    XCUIElement *field = app.searchFields.firstMatch;
    [field tap];
    XCTAssert([app.keyboards.firstMatch waitForExistenceWithTimeout:5], @"no keyboard the second time");
    [field typeText:[@"" stringByPaddingToLength:5 withString:XCUIKeyboardKeyDelete startingAtIndex:0]];
    [field typeText:@"parcelbox\n"];
    [self waitFor:@"Parcelbox"];
    [self gone:@"Ada Moreno"];
    [self newsIsWhole];
    [self shot:@"11-search-again"];
}

/// The line above the list has room for its words.
- (void)newsIsWhole {
    XCUIElement *news = app.buttons[@"news"];
    XCTAssert([news waitForExistenceWithTimeout:5], @"no line above the list");
    CGRect at = news.frame, list = app.scrollViews[@"list"].frame;
    XCTAssert(at.size.width > 60 && at.size.height > 28, @"cut: %@", NSStringFromCGRect(at));
    XCTAssertEqualWithAccuracy(CGRectGetMidX(at), CGRectGetMidX(list), 1);
}

/// Everything set aside: the desktop's inbox zero, in the middle of the list.
- (void)testInboxZero {
    [self relaunch:@[ @"--tabs5" ]];
    [[self labelled:@"Parcelbox"] pressForDuration:1.0];
    [self waitFor:@"1 selected"];
    [app.buttons[@"Select all"].firstMatch tap];
    [app.buttons[@"later"].firstMatch tap];
    XCUIElement *title = [self waitFor:@"Inbox zero"];
    [self waitFor:@"Nothing left to drain"];
    XCTAssertEqualWithAccuracy(CGRectGetMidY(title.frame), app.frame.size.height / 2, 140);
    [NSThread sleepForTimeInterval:6]; // the toast leaves
    [self shot:@"20-inbox-zero"];
}

/// A row's menu is right over or under the row, and not at the screen's foot.
- (void)testASettingsMenuPointsAtItsRow {
    app.launchArguments = @[ @"--fake", @"--tabs5" ];
    [app launch];
    [self waitFor:@"Ada Moreno"];
    [app.buttons[@"Settings"] tap];
    XCUIElement *row = [app.tables.cells containingPredicate:[NSPredicate predicateWithFormat:@"label BEGINSWITH 'Receipts'"]].firstMatch;
    XCTAssert([row waitForExistenceWithTimeout:5]);
    CGRect at = row.frame;
    [row tap];
    XCUIElement *change = app.buttons[@"Change"], *remove = app.buttons[@"Remove"];
    XCTAssert([remove waitForExistenceWithTimeout:5]);
    [self shot:@"19-settings-menu"];
    CGFloat over = CGRectGetMinY(at) - CGRectGetMaxY(remove.frame), under = CGRectGetMinY(change.frame) - CGRectGetMaxY(at);
    XCTAssert((over >= 0 && over < 60) || (under >= 0 && under < 120), @"over %f, under %f", over, under);
}

- (void)testSettings {
    [self tapLabel:@"Settings"];
    [self waitFor:@"Mail's own colors"];
    [self shot:@"12-settings"];
    XCTAssertFalse(app.switches[@"Motion"].exists);
    [[app.navigationBars.buttons elementBoundByIndex:0] tap];
    [self waitFor:@"Ada Moreno"];
}

- (void)flickFrom:(CGFloat)from to:(CGFloat)to {
    [[self x:200 y:from] pressForDuration:0.01 thenDragToCoordinate:[self x:200 y:to]
                             withVelocity:XCUIGestureVelocityFast thenHoldForDuration:0];
}

- (void)testListKeepsMovingAfterAFlick {
    CGFloat before = [self row:@"Mara Lind"];
    [self flickFrom:600 to:450];
    // The finger went 150 points; the list goes on well past that.
    XCUIElement *row = [self labelled:@"Mara Lind"];
    XCTAssert(!row.exists || CGRectGetMidY(row.frame) < before - 300, @"no momentum");
    [self shot:@"18-flicked"];
    // The status bar's tap goes back to the top.
    XCUIApplication *system = [[XCUIApplication alloc] initWithBundleIdentifier:@"com.apple.springboard"];
    [system.statusBars.firstMatch tap];
    [self waitFor:@"Ada Moreno"];
}

- (void)testBouncesBackAtTheEnds {
    CGFloat top = [self row:@"Ada Moreno"];
    // Pulled and held, which is also the system's pull to refresh.
    [[self x:200 y:300] pressForDuration:0.01 thenDragToCoordinate:[self x:200 y:700]
                            withVelocity:300 thenHoldForDuration:1.5];
    [NSThread sleepForTimeInterval:2];
    XCTAssertEqualWithAccuracy([self row:@"Ada Moreno"], top, 1);
    for (int i = 0; i < 4; i++) [self flickFrom:700 to:200];
    CGFloat end = [self row:@"How did we do?"];
    [[self x:200 y:600] pressForDuration:0.01 thenDragToCoordinate:[self x:200 y:200]];
    [NSThread sleepForTimeInterval:2];
    XCTAssertEqualWithAccuracy([self row:@"How did we do?"], end, 1);
    [self shot:@"19-end"];
}

- (void)testSwipeScrollsAtTheEdge {
    // Mostly sideways, ending in the zone at the list's foot, and held there.
    CGFloat height = app.frame.size.height;
    [[self x:40 y:height - 160] pressForDuration:0.05 thenDragToCoordinate:[self x:360 y:height - 40]
                                    withVelocity:400 thenHoldForDuration:3];
    XCUIElement *toast = [self waitFor:@"rchived"];
    NSInteger rows = [[toast.label componentsSeparatedByCharactersInSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet]
        componentsJoinedByString:@""].integerValue;
    NSLog(@"autoscroll took %ld rows", (long)rows);
    // Rows beyond the screen's, at a pace one can stop: about four a second.
    XCTAssert(rows > 7 && rows < 19, @"%ld rows", (long)rows);
    [self shot:@"20-autoscrolled"];
}

- (void)testSelectionMenu {
    [[self x:200 y:[self row:@"GitHub"]] pressForDuration:1.0];
    [self waitFor:@"1 selected"];
    [app.toolbars.buttons[@"more"] tap];
    [self shot:@"21-menu"];
    // The bar above has a button of the same name; the menu's comes after it.
    XCUIElementQuery *same = [app.buttons matchingPredicate:[NSPredicate predicateWithFormat:@"label == %@", @"Select same sender"]];
    [[same elementBoundByIndex:same.count - 1] tap];
    [self waitFor:@"3 selected"];
    [self tapLabel:@"Clear selection"];
    [self gone:@"selected"];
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
