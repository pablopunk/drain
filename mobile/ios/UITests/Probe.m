// What a screenshot can't show: a moving list caught under a finger, and the scrolling frame by
// frame, as the app's own probe wrote it to $SHOTS (`App/Testing.m`).
#import <XCTest/XCTest.h>

// XCTest's own, which waits for the screen to come to rest before every gesture; these make a
// gesture whole, so that a touch can land while the list still moves.
@interface XCPointerEventPath : NSObject
- (instancetype)initForTouchAtPoint:(CGPoint)point offset:(NSTimeInterval)offset;
- (void)moveToPoint:(CGPoint)point atOffset:(NSTimeInterval)offset;
- (void)liftUpAtOffset:(NSTimeInterval)offset;
@end
@interface XCSynthesizedEventRecord : NSObject
- (instancetype)initWithName:(NSString *)name interfaceOrientation:(UIInterfaceOrientation)orientation;
- (void)addPointerEventPath:(XCPointerEventPath *)path;
- (BOOL)synthesizeWithError:(NSError **)error;
@end

@interface Probe : XCTestCase
@end

@implementation Probe {
    XCUIApplication *app;
}

- (void)launch:(NSArray<NSString *> *)more probe:(NSString *)name {
    self.continueAfterFailure = NO;
    app = [XCUIApplication new];
    app.launchArguments = [@[ @"--fake" ] arrayByAddingObjectsFromArray:more];
    NSString *dir = NSProcessInfo.processInfo.environment[@"SHOTS"];
    app.launchEnvironment = @{@"DRAIN_PROBE" : [dir stringByAppendingPathComponent:name]};
    [app launch];
    XCTAssert([[self labelled:@"Ada Moreno"] waitForExistenceWithTimeout:8]);
}
- (XCUIElement *)labelled:(NSString *)label {
    return [[app descendantsMatchingType:XCUIElementTypeAny]
        matchingPredicate:[NSPredicate predicateWithFormat:@"label CONTAINS %@", label]].firstMatch;
}
- (XCPointerEventPath *)flickAt:(NSTimeInterval)at {
    XCPointerEventPath *path = [[XCPointerEventPath alloc] initForTouchAtPoint:CGPointMake(200, 700) offset:at];
    [path moveToPoint:CGPointMake(200, 620) atOffset:at + 0.03];
    [path moveToPoint:CGPointMake(200, 300) atOffset:at + 0.1];
    [path liftUpAtOffset:at + 0.1];
    return path;
}
- (void)play:(NSArray<XCPointerEventPath *> *)paths {
    XCSynthesizedEventRecord *record = [[XCSynthesizedEventRecord alloc] initWithName:@"drain"
                                                                 interfaceOrientation:UIInterfaceOrientationPortrait];
    for (XCPointerEventPath *path in paths) [record addPointerEventPath:path];
    NSError *error = nil;
    XCTAssert([record synthesizeWithError:&error], @"%@", error);
}

// A finger through `points`, each reached that many seconds after it landed.
- (void)finger:(NSArray<NSArray<NSNumber *> *> *)points {
    CGPoint from = CGPointMake(points[0][0].doubleValue, points[0][1].doubleValue);
    XCPointerEventPath *path = [[XCPointerEventPath alloc] initForTouchAtPoint:from offset:0];
    for (NSArray<NSNumber *> *p in points)
        if (p[2].doubleValue > 0)
            [path moveToPoint:CGPointMake(p[0].doubleValue, p[1].doubleValue) atOffset:p[2].doubleValue];
    [path liftUpAtOffset:points.lastObject[2].doubleValue + 0.05];
    [self play:@[ path ]];
}
- (void)shot:(NSString *)name {
    NSString *dir = NSProcessInfo.processInfo.environment[@"SHOTS"];
    [XCUIScreen.mainScreen.screenshot.PNGRepresentation
        writeToFile:[dir stringByAppendingPathComponent:[name stringByAppendingString:@".png"]] atomically:YES];
}
- (CGFloat)firstRow {
    return CGRectGetMidY([self labelled:@"Ada Moreno"].frame);
}
/// The probe's samples: how far from resting at the top the list was, and whether refreshing.
- (NSArray<NSArray<NSNumber *> *> *)samples:(NSString *)name {
    [NSThread sleepForTimeInterval:2];
    NSString *path = [NSProcessInfo.processInfo.environment[@"SHOTS"] stringByAppendingPathComponent:name];
    NSString *all = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *line in [all componentsSeparatedByString:@"\n"]) {
        NSArray<NSString *> *f = [line componentsSeparatedByString:@" "];
        if (f.count >= 8) [out addObject:@[ @(f[6].doubleValue), @(f[7].intValue) ]];
    }
    XCTAssert(out.count > 120, @"no samples");
    return [out subarrayWithRange:NSMakeRange(60, out.count - 60)];
}

// Sideways from the first row, however the thumb wanders: the list stays where it is.
- (void)testSwipesDoNotMoveTheList {
    [self launch:@[ @"--many", @"--tabs5" ] probe:@"probe-swipes.txt"];
    [NSThread sleepForTimeInterval:2];
    CGFloat y = [self firstRow];
    for (NSNumber *way in @[ @1, @-1 ]) {
        CGFloat s = way.doubleValue, x = s > 0 ? 60 : 340;
        // Slightly off the level, downwards, as a thumb swipes.
        [self finger:@[ @[ @(x), @(y), @0 ], @[ @(x + s * 90), @(y + 50), @0.2 ] ]];
        // Well off it.
        [self finger:@[ @[ @(x), @(y), @0 ], @[ @(x + s * 100), @(y + 84), @0.25 ] ]];
        // A slow start that wobbles downwards first.
        [self finger:@[ @[ @(x), @(y), @0 ], @[ @(x + s * 3), @(y + 4), @0.2 ], @[ @(x + s * 12), @(y + 9), @0.35 ],
                        @[ @(x + s * 100), @(y + 40), @0.7 ] ]];
        // Sideways, then down over more rows.
        [self finger:@[ @[ @(x), @(y), @0 ], @[ @(x + s * 80), @(y + 6), @0.15 ], @[ @(x + s * 90), @(y + 300), @0.8 ],
                        @[ @(x + s * 90), @(y + 300), @1.2 ] ]];
        // Down over rows, then up past the first and the bar, and back to where it began.
        [self finger:@[ @[ @(x), @(y), @0 ], @[ @(x + s * 70), @(y + 10), @0.15 ], @[ @(x + s * 80), @(y + 250), @0.6 ],
                        @[ @(x + s * 80), @(y - 100), @1.3 ], @[ @(x + s * 80), @(y - 100), @2.3 ], @[ @(x), @(y), @2.8 ] ]];
    }
    [self shot:@"34-swiped"];
    double low = 0, high = 0;
    int refreshed = 0;
    for (NSArray<NSNumber *> *at in [self samples:@"probe-swipes.txt"]) {
        low = MIN(low, at[0].doubleValue);
        high = MAX(high, at[0].doubleValue);
        refreshed |= at[1].intValue;
    }
    XCTAssertEqualWithAccuracy(low, 0, 1, @"pulled down");
    XCTAssertEqualWithAccuracy(high, 0, 1, @"scrolled");
    XCTAssertFalse(refreshed);
}

// The reverse: a scroll that leans to a side stays a scroll, and takes no row with it.
- (void)testALeaningScrollSwipesNothing {
    [self launch:@[ @"--many" ] probe:@"probe-lean.txt"];
    [NSThread sleepForTimeInterval:2];
    for (NSNumber *way in @[ @1, @-1 ]) {
        CGFloat s = way.doubleValue, x = 200;
        [self finger:@[ @[ @(x), @600, @0 ], @[ @(x + s * 130), @380, @0.25 ] ]];
        [self finger:@[ @[ @(x), @600, @0 ], @[ @(x + s * 3), @585, @0.2 ], @[ @(x + s * 150), @400, @0.6 ] ]];
    }
    XCTAssertFalse([self labelled:@"rchived"].exists);
    XCTAssertFalse([self labelled:@"to later"].exists);
    double high = 0;
    for (NSArray<NSNumber *> *at in [self samples:@"probe-lean.txt"]) high = MAX(high, at[0].doubleValue);
    XCTAssert(high > 300, @"did not scroll: %f", high);
}

- (void)testFlickingALongList {
    [self launch:@[ @"--many" ] probe:@"probe-list.txt"];
    for (int i = 0; i < 6; i++) {
        [self play:@[ [self flickAt:0] ]];
        [NSThread sleepForTimeInterval:1.2];
    }
    [NSThread sleepForTimeInterval:3];
}

// The tabs' counts are worked out from every mail, so they are there too.
- (void)testFlickingWithTabs {
    [self launch:@[ @"--many", @"--tabs12" ] probe:@"probe-tabs.txt"];
    for (int i = 0; i < 6; i++) {
        [self play:@[ [self flickAt:0] ]];
        [NSThread sleepForTimeInterval:1.2];
    }
    [NSThread sleepForTimeInterval:3];
}

- (void)testCatchingAMovingList {
    [self launch:@[ @"--many" ] probe:@"probe-catch.txt"];
    XCPointerEventPath *finger = [[XCPointerEventPath alloc] initForTouchAtPoint:CGPointMake(200, 400) offset:0];
    [finger liftUpAtOffset:0.1];
    [self play:@[ [self flickAt:0] ]];
    [NSThread sleepForTimeInterval:0.3];
    [self play:@[ finger ]];
    [NSThread sleepForTimeInterval:3];
    // The touch stopped the list, and opened nothing.
    XCTAssert(![self labelled:@"1 of"].exists, @"the touch opened a mail");
}

- (void)testMailGlidesAsTheListDoes {
    [self launch:@[] probe:@"probe-reader.txt"];
    [[self labelled:@"Ada Moreno"] tap];
    XCTAssert([app.webViews.firstMatch waitForExistenceWithTimeout:8]);
    [NSThread sleepForTimeInterval:2];
    [self play:@[ [self flickAt:0] ]];
    [NSThread sleepForTimeInterval:4];
}

@end
