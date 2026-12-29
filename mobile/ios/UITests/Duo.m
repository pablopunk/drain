// The iPhone Duo, folded and unfolded, held both ways: where the bars go, and a PNG of every screen
// that has one. Skipped on anything without a hinge. $LOOK names the run's shots, for one in the
// dark (`simctl ui <sim> appearance dark`).
#import <XCTest/XCTest.h>

@interface Duo : XCTestCase
@end

@implementation Duo {
    XCUIApplication *app;
    NSString *look;
}

- (void)setUp {
    self.continueAfterFailure = NO;
    if (@available(iOS 27.1, *))
        if (XCUIDevice.sharedDevice.hinge) return;
    XCTSkip(@"no hinge");
}
- (void)tearDown {
    if (@available(iOS 27.1, *)) XCUIDevice.sharedDevice.hinge.angle = 0;
    XCUIDevice.sharedDevice.orientation = UIDeviceOrientationPortrait;
}

- (XCUIElement *)labelled:(NSString *)label {
    return [[app descendantsMatchingType:XCUIElementTypeAny]
        matchingPredicate:[NSPredicate predicateWithFormat:@"label CONTAINS %@", label]].firstMatch;
}
- (XCUIElement *)waitFor:(NSString *)label {
    XCUIElement *e = [self labelled:label];
    if (![e waitForExistenceWithTimeout:8]) [self shot:@"failed"];
    XCTAssert(e.exists, @"%@: no element %@", look, label);
    return e;
}
- (void)shot:(NSString *)name {
    [NSThread sleepForTimeInterval:1.5];
    NSString *dir = NSProcessInfo.processInfo.environment[@"SHOTS"];
    [XCUIScreen.mainScreen.screenshot.PNGRepresentation
        writeToFile:[dir stringByAppendingPathComponent:[NSString stringWithFormat:@"duo-%@-%@.png", look, name]]
        atomically:YES];
}
- (void)launch:(NSArray<NSString *> *)args {
    app.launchArguments = args;
    [app launch];
}

/// Nothing of the list or the tabs runs under the system's column, and there is no bar over it.
- (void)checkBeside {
    XCUIElement *settings = app.buttons[@"Settings"], *search = app.buttons[@"Search"];
    XCTAssert(settings.exists && search.exists, @"%@", look);
    XCTAssertEqual([app.buttons matchingPredicate:[NSPredicate predicateWithFormat:@"label == 'Search'"]].count, 1,
                   @"%@: one search button", look);
    CGRect s = settings.frame, f = search.frame, list = app.scrollViews[@"list"].frame;
    if (CGRectGetMidX(s) < app.frame.size.width * 0.75) return; // bars across, as on any iPhone
    XCTAssertEqualWithAccuracy(CGRectGetMidX(s), CGRectGetMidX(f), 1, @"%@: one column", look);
    XCTAssert(CGRectGetMinY(f) - CGRectGetMaxY(s) < 24, @"%@: together", look);
    XCTAssert(CGRectGetMaxX(list) <= CGRectGetMinX(s), @"%@: rows under the column", look);
    XCTAssert(CGRectGetMinY([self labelled:@"All"].frame) < 40, @"%@: the tabs are not at the top", look);
    for (XCUIElement *tab in app.scrollViews.buttons.allElementsBoundByIndex)
        if ([tab.label hasPrefix:@"Later"]) XCTAssert(CGRectGetMaxX(tab.frame) <= CGRectGetMinX(s), @"%@", look);
}

- (void)screens {
    [self launch:@[ @"--fake", @"--tabs5" ]];
    [self waitFor:@"Ada Moreno"];
    [self shot:@"1-list"];
    [self checkBeside];

    [[self labelled:@"Parcelbox"] pressForDuration:1.0];
    [self waitFor:@"1 selected"];
    [self shot:@"2-selected"];
    [app.buttons[@"Clear selection"] tap];
    [self waitFor:@"Ada Moreno"];
    [self checkBeside];

    [app.buttons[@"Search"] tap];
    XCTAssert([app.searchFields.firstMatch waitForExistenceWithTimeout:5], @"%@: no search field", look);
    [app typeText:@"lunch"];
    [self shot:@"3-search"];
    [self launch:@[ @"--fake", @"--tabs5" ]];

    [[self waitFor:@"Ada Moreno"] tap];
    XCTAssert([app.toolbars.buttons[@"archive"] waitForExistenceWithTimeout:5], @"%@", look);
    [self shot:@"4-reader"];
    [self launch:@[ @"--fake", @"--tabs5" ]];

    [self waitFor:@"Ada Moreno"];
    [app.buttons[@"Settings"] tap];
    [self waitFor:@"Mail's own colors"];
    [self shot:@"5-settings"];
    [[self labelled:@"Add category"] tap];
    XCTAssert([app.buttons[@"Cancel"] waitForExistenceWithTimeout:5], @"%@", look);
    [self shot:@"7-sheet"];

    app.launchEnvironment = @{ @"DRAIN_SCAN_DENIED" : @"1" };
    [self launch:@[ @"--wipe" ]];
    [[self waitFor:@"Scan from another device"] tap];
    XCTAssert([app.buttons[@"Close"] waitForExistenceWithTimeout:8], @"%@", look);
    [self shot:@"6-scanner"];
    app.launchEnvironment = @{};
}

- (void)posture:(CGFloat)angle name:(NSString *)name {
    app = [XCUIApplication new];
    if (@available(iOS 27.1, *)) XCUIDevice.sharedDevice.hinge.angle = angle;
    for (NSNumber *way in @[ @(UIDeviceOrientationPortrait), @(UIDeviceOrientationLandscapeLeft) ]) {
        XCUIDevice.sharedDevice.orientation = way.integerValue;
        look = [NSString stringWithFormat:@"%@-%@-%@", name,
                way.integerValue == UIDeviceOrientationPortrait ? @"port" : @"land",
                NSProcessInfo.processInfo.environment[@"LOOK"] ?: @"light"];
        [self screens];
    }
}

- (void)testFolded { [self posture:0 name:@"folded"]; }
- (void)testUnfolded { [self posture:M_PI name:@"open"]; }

- (XCUIElement *)tab:(NSString *)name {
    return [app.scrollViews.buttons matchingPredicate:[NSPredicate predicateWithFormat:@"label BEGINSWITH %@", name]].firstMatch;
}
- (XCUICoordinate *)x:(CGFloat)x y:(CGFloat)y {
    return [[app coordinateWithNormalizedOffset:CGVectorMake(0, 0)] coordinateWithOffset:CGVectorMake(x, y)];
}
- (void)carry:(XCUIElement *)tab to:(CGFloat)x hold:(NSTimeInterval)hold {
    // By its near half: a tab the column cuts has its middle under it.
    CGFloat y = CGRectGetMidY(tab.frame), from = MIN(CGRectGetMidX(tab.frame), CGRectGetMinX(tab.frame) + 30);
    [[self x:from y:y] pressForDuration:1 thenDragToCoordinate:[self x:x y:y]
                                              withVelocity:200 thenHoldForDuration:hold];
    [NSThread sleepForTimeInterval:1];
}

/// Folded, a held tab moves along the bar that ends at the column, and scrolls it from there.
- (void)testDragsTabsBesideTheColumn {
    app = [XCUIApplication new];
    look = @"drag";
    [self launch:@[ @"--fake", @"--tabs5" ]];
    XCTAssert([[self tab:@"Travel"] waitForExistenceWithTimeout:8]);
    // The last tabs are beyond the column until the bar is scrolled.
    CGFloat y = CGRectGetMidY([self tab:@"All"].frame);
    [[self x:CGRectGetMaxX(app.scrollViews[@"list"].frame) - 20 y:y] pressForDuration:0.01
        thenDragToCoordinate:[self x:20 y:y] withVelocity:XCUIGestureVelocityFast thenHoldForDuration:0];
    [NSThread sleepForTimeInterval:1.5];
    [self carry:[self tab:@"Work"] to:CGRectGetMidX([self tab:@"Travel"].frame) - 20 hold:0.5];
    XCTAssert(CGRectGetMinX([self tab:@"Work"].frame) < CGRectGetMinX([self tab:@"Travel"].frame), @"not moved");
    [self shot:@"1-moved"];

    [self launch:@[ @"--fake", @"--tabs12" ]];
    XCTAssert([[self tab:@"Receipts"] waitForExistenceWithTimeout:8]);
    CGFloat column = CGRectGetMinX(app.buttons[@"Settings"].frame), end = CGRectGetMaxX(app.scrollViews[@"list"].frame);
    [self carry:[self tab:@"Receipts"] to:end - 4 hold:5];
    XCTAssert(CGRectGetMinX([self tab:@"Receipts"].frame) > CGRectGetMinX([self tab:@"Security alerts"].frame),
              @"it did not reach the end");
    XCTAssert(CGRectGetMaxX([self tab:@"Receipts"].frame) <= column, @"under the column");
    [self shot:@"2-edge"];
}

/// Unfolding and folding with the app open moves the bars without a relaunch.
- (void)testFoldsWhileOpen {
    app = [XCUIApplication new];
    look = @"fold";
    [self launch:@[ @"--fake", @"--tabs5" ]];
    [self waitFor:@"Ada Moreno"];
    if (@available(iOS 27.1, *)) XCUIDevice.sharedDevice.hinge.angle = M_PI;
    [self shot:@"1-opened"];
    [self checkBeside];
    if (@available(iOS 27.1, *)) XCUIDevice.sharedDevice.hinge.angle = 0;
    [self shot:@"2-closed"];
    [self checkBeside];
}

@end
