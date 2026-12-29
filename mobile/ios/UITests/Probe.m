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
