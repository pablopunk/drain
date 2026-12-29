// The categories' order, changed by dragging their tabs and their rows in the settings, on the
// made-up inbox's made-up categories (`--tabs5`, `--tabs12`).
#import <XCTest/XCTest.h>

@interface Reorder : XCTestCase
@end

@implementation Reorder {
    XCUIApplication *app;
}

- (void)setUp {
    self.continueAfterFailure = NO;
    app = [XCUIApplication new];
}

- (void)launch:(NSString *)tabs {
    app.launchArguments = @[ @"--fake", tabs ];
    [app launch];
    XCTAssert([[self tab:@"All"] waitForExistenceWithTimeout:8]);
}

- (XCUIElement *)tab:(NSString *)name {
    return [app.scrollViews.buttons matchingPredicate:[NSPredicate predicateWithFormat:@"label BEGINSWITH %@", name]].firstMatch;
}
- (XCUIElement *)row:(NSString *)name {
    return [app.tables.cells containingPredicate:[NSPredicate predicateWithFormat:@"label BEGINSWITH %@", name]].firstMatch;
}
- (CGFloat)left:(NSString *)name { return CGRectGetMinX([self tab:name].frame); }
- (CGFloat)top:(NSString *)name { return CGRectGetMinY([self row:name].frame); }

- (XCUICoordinate *)x:(CGFloat)x y:(CGFloat)y {
    return [[app coordinateWithNormalizedOffset:CGVectorMake(0, 0)] coordinateWithOffset:CGVectorMake(x, y)];
}
/// Holds what is at `from` until it lifts, takes it to `to` and keeps it there.
- (void)carry:(CGPoint)from to:(CGPoint)to hold:(NSTimeInterval)hold {
    [[self x:from.x y:from.y] pressForDuration:1 thenDragToCoordinate:[self x:to.x y:to.y]
                                  withVelocity:200 thenHoldForDuration:hold];
    [NSThread sleepForTimeInterval:1];
}
- (CGPoint)middle:(XCUIElement *)e { return CGPointMake(CGRectGetMidX(e.frame), CGRectGetMidY(e.frame)); }

- (void)shot:(NSString *)name {
    [NSThread sleepForTimeInterval:1];
    NSString *dir = NSProcessInfo.processInfo.environment[@"SHOTS"];
    [XCUIScreen.mainScreen.screenshot.PNGRepresentation
        writeToFile:[dir stringByAppendingPathComponent:[name stringByAppendingString:@".png"]] atomically:YES];
}

/// Whether anything can be read on `e`: its middle is not all one color.
- (BOOL)readable:(XCUIElement *)e {
    CGImageRef image = e.screenshot.image.CGImage;
    size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
    NSMutableData *gray = [NSMutableData dataWithLength:w * h];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceGray();
    CGContextRef to = CGBitmapContextCreate(gray.mutableBytes, w, h, 8, w, space, (CGBitmapInfo)kCGImageAlphaNone);
    CGContextDrawImage(to, CGRectMake(0, 0, w, h), image);
    CGContextRelease(to);
    CGColorSpaceRelease(space);
    const uint8_t *at = gray.bytes;
    uint8_t least = 255, most = 0;
    for (size_t y = h / 3; y < h * 2 / 3; y++)
        for (size_t x = w / 4; x < w * 3 / 4; x++) {
            least = MIN(least, at[y * w + x]);
            most = MAX(most, at[y * w + x]);
        }
    return most - least > 80;
}

- (void)testHoldingATabLeavesTheSelectedOneReadable {
    [self launch:@"--tabs5"];
    // One beside the held tab, so that both are on screen.
    [[self tab:@"Travel"] tap];
    [NSThread sleepForTimeInterval:1];
    XCTAssert([self readable:[self tab:@"Travel"]]);
    [[self tab:@"Work"] pressForDuration:1];
    [NSThread sleepForTimeInterval:1];
    [self shot:@"44-reorder-held"];
    XCTAssert([self tab:@"Travel"].isSelected);
    XCTAssert([self readable:[self tab:@"Travel"]], @"the pill covers the selected tab's name");
}

- (void)testDragATab {
    [self launch:@"--tabs5"];
    [[self tab:@"Travel"] tap];
    XCTAssert([self left:@"Travel"] < [self left:@"Work"]);
    [self shot:@"40-reorder-before"];
    CGPoint work = [self middle:[self tab:@"Work"]], first = [self middle:[self tab:@"Receipts"]];
    [self carry:work to:CGPointMake(first.x - 60, first.y) hold:0.5];
    XCTAssert([self left:@"Work"] < [self left:@"Receipts"], @"the tab did not move");
    XCTAssert([self left:@"Receipts"] < [self left:@"Travel"]);
    XCTAssert([self tab:@"Travel"].isSelected, @"the selected tab changed");
    // All and Later stay where they are, however far left a tab is taken.
    [self carry:[self middle:[self tab:@"Receipts"]] to:CGPointMake(5, first.y) hold:0.5];
    XCTAssert([self left:@"All"] < [self left:@"Later"] && [self left:@"Later"] < [self left:@"Receipts"]);
    XCTAssert([self left:@"Receipts"] < [self left:@"Work"]);
    [self shot:@"41-reorder-tabs"];
    // The settings have the same order.
    [[self labelled:@"Settings"] tap];
    XCTAssert([[self row:@"Travel"] waitForExistenceWithTimeout:5]);
    XCTAssert([self top:@"Receipts"] < [self top:@"Work"] && [self top:@"Work"] < [self top:@"Travel"]);
}

- (XCUIElement *)labelled:(NSString *)label {
    return [[app descendantsMatchingType:XCUIElementTypeAny]
        matchingPredicate:[NSPredicate predicateWithFormat:@"label CONTAINS %@", label]].firstMatch;
}

- (void)testDragARowInSettings {
    [self launch:@"--tabs5"];
    [[self tab:@"Work"] tap];
    [[self labelled:@"Settings"] tap];
    XCTAssert([[self row:@"Travel"] waitForExistenceWithTimeout:5]);
    CGPoint work = [self middle:[self row:@"Work"]], first = [self middle:[self row:@"Receipts"]];
    [self carry:work to:CGPointMake(work.x, first.y - 10) hold:1];
    XCTAssert([self top:@"Work"] < [self top:@"Receipts"], @"the row did not move");
    XCTAssert([self top:@"Receipts"] < [self top:@"Travel"]);
    [self shot:@"42-reorder-settings"];
    [[app.navigationBars.buttons elementBoundByIndex:0] tap];
    XCTAssert([[self tab:@"Work"] waitForExistenceWithTimeout:5]);
    XCTAssert([self left:@"Work"] < [self left:@"Receipts"]);
    XCTAssert([self tab:@"Work"].isSelected);
}

- (void)testATabHeldAtTheEdgeScrollsTheBar {
    [self launch:@"--tabs12"];
    CGPoint first = [self middle:[self tab:@"Receipts"]];
    [self carry:first to:CGPointMake(app.frame.size.width - 4, first.y) hold:5];
    CGFloat last = [self left:@"Security alerts"];
    XCTAssert([self left:@"Receipts"] > last, @"it did not reach the end");
    XCTAssert(CGRectGetMaxX([self tab:@"Receipts"].frame) <= app.frame.size.width);
    [self shot:@"43-reorder-edge"];
}

@end
