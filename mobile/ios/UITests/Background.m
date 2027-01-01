// The refresh iOS runs while drain is away (`App/Background.m`), with accounts imported as
// `Transfer.m` does and a made-up server (`Testing.m`). The simulator schedules no refresh, so a
// notification starts one, and a late screen stands for a launch in the background.
#import <XCTest/XCTest.h>
#import <notify.h>

@interface Background : XCTestCase
@end

@implementation Background {
    XCUIApplication *app;
    NSString *dir;
}

// What the desktop showed for ada@example.org and grace@example.org, made up.
static NSArray<NSString *> *codes(void) { return @[
    @"drain1.vm1vkzslwd7okWGsX5M2KoNNAVfL4LAKMUHFKXQSltY.0.4.eyJjbGllbnRzIjpbeyJpZCI6IjExMTExMS1tYWRldXBkZXNrdG9wLmFwcHMuZ29vZ2xldXNlcmNvbnRlbnQuY29tIiwic2VjcmV0IjoibWFkZXVwLWRlc2t0b3Atc2VjcmV0In1dLCJhY2NvdW50cyI6W3siYWRkcmVzcyI6ImFkYUBleGFtcGxlLm9yZyIsInRva2VuIjoiMS8vbWFkZXVwLWFkYSIsImNsaWVudCI6MH0seyJhZGRyZXNzIjoiZ3Jh",
    @"drain1.vm1vkzslwd7okWGsX5M2KoNNAVfL4LAKMUHFKXQSltY.1.4.Y2VAZXhhbXBsZS5vcmciLCJ0b2tlbiI6IjEvL21hZGV1cC1ncmFjZSIsImNsaWVudCI6MH1dLCJhaSI6dHJ1ZSwibW9kZWwiOiJvcGVuYWkvZ3B0LTYtbHVuYS1kZWNpc2lvbnMiLCJ0aHJlc2hvbGQiOjAuNiwiY2F0ZWdvcmllcyI6W3siaWQiOiJrMSIsIm5hbWUiOiJJbnZvaWNlcyIsImRlc2NyaXB0aW9uIjoiQmlsbHMsIHJlY2VpcHRzIGFu",
    @"drain1.vm1vkzslwd7okWGsX5M2KoNNAVfL4LAKMUHFKXQSltY.2.4.ZCBwYXltZW50IGNvbmZpcm1hdGlvbnMuIn0seyJpZCI6ImsyIiwibmFtZSI6IlRyYXZlbCIsImRlc2NyaXB0aW9uIjoiRmxpZ2h0cywgaG90ZWxzIGFuZCBib29raW5ncy4ifSx7ImlkIjoiazMiLCJuYW1lIjoiTmVlZHMgcmVwbHkiLCJkZXNjcmlwdGlvbiI6IlNvbWVvbmUgaXMgd2FpdGluZyBmb3IgbXkgYW5zd2VyLiJ9XSwia2V5Ijoic2st",
    @"drain1.vm1vkzslwd7okWGsX5M2KoNNAVfL4LAKMUHFKXQSltY.3.4.b3ItdjEtbWFkZXVwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAifQ"
]; }

- (NSString *)file:(NSString *)name { return [dir stringByAppendingPathComponent:name]; }
- (void)write:(NSString *)text to:(NSString *)name {
    [text writeToFile:[self file:name] atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
- (void)remove:(NSString *)name { [NSFileManager.defaultManager removeItemAtPath:[self file:name] error:nil]; }
- (NSString *)log { return [NSString stringWithContentsOfFile:[self file:@"log"] encoding:NSUTF8StringEncoding error:nil] ?: @""; }

- (void)serve:(NSArray<NSString *> *)subjects {
    NSMutableString *lines = [NSMutableString string];
    for (NSUInteger i = 0; i < subjects.count; i++)
        [lines appendFormat:@"%lx|Nora <nora@example.org>|%@\n", 0xa0 + (unsigned long)i, subjects[i]];
    [self write:lines to:@"mail"];
}

- (void)launch:(NSArray<NSString *> *)args env:(NSDictionary *)more {
    [app terminate];
    [self remove:@"log"];
    NSMutableDictionary *env = [@{
        @"DRAIN_SCAN_FEED" : dir, @"DRAIN_NET_STUB" : [self file:@"requests"], @"DRAIN_LOG" : [self file:@"log"],
        @"DRAIN_NET_MAIL" : [self file:@"mail"], @"DRAIN_NET_HANG" : [self file:@"hang"],
        @"DRAIN_KEYCHAIN_LOCKED" : [self file:@"locked"],
    } mutableCopy];
    [env addEntriesFromDictionary:more ?: @{}];
    app.launchEnvironment = env;
    app.launchArguments = args;
    [app launch];
}
- (void)launch { [self launch:@[] env:nil]; }
/// As iOS launches it for a refresh: no screen.
- (void)launchInBackground:(NSDictionary *)more {
    NSMutableDictionary *env = [@{ @"DRAIN_SCENE_DELAY" : @"600" } mutableCopy];
    [env addEntriesFromDictionary:more ?: @{}];
    [self launch:@[] env:env];
}

- (XCUIElement *)labelled:(NSString *)label {
    return [[app descendantsMatchingType:XCUIElementTypeAny]
        matchingPredicate:[NSPredicate predicateWithFormat:@"label CONTAINS %@", label]].firstMatch;
}
- (XCUIElement *)waitFor:(NSString *)label {
    XCUIElement *e = [self labelled:label];
    XCTAssert([e waitForExistenceWithTimeout:15], @"no element %@\n%@", label, [self log]);
    return e;
}
- (NSUInteger)times:(NSString *)text { return [[self log] componentsSeparatedByString:text].count - 1; }
- (void)logged:(NSString *)text {
    for (int i = 0; i < 150 && ![self times:text]; i++) [NSThread sleepForTimeInterval:0.1];
    XCTAssert([self times:text], @"never logged %@\n%@", text, [self log]);
}
/// A run's requests and its own line, for the report.
- (void)report:(NSString *)name {
    for (NSString *line in [[self log] componentsSeparatedByString:@"\n"])
        if ([line containsString:@"sync run:"] || [line hasPrefix:@"http "]) NSLog(@"MEASURE %@: %@", name, line);
}
- (void)leave {
    [XCUIDevice.sharedDevice pressButton:XCUIDeviceButtonHome];
    [NSThread sleepForTimeInterval:2];
}
- (void)trigger:(NSString *)what { notify_post([@"com.pablopunk.drain.test." stringByAppendingString:what].UTF8String); }

- (void)setUp {
    self.continueAfterFailure = NO;
    dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    [self write:[codes() componentsJoinedByString:@"\n"] to:@"codes.txt"];
    [self serve:@[ @"First note" ]];
    app = [XCUIApplication new];
    [self launch:@[ @"--wipe" ] env:nil];
    [[self waitFor:@"Scan from another device"] tap];
    [self waitFor:@"From your other device"];
    [app.buttons[@"Import"] tap];
    [self waitFor:@"First note"];
    [NSThread sleepForTimeInterval:3];
}

/// Nothing of the new mail waits for a pull or a tap.
- (void)listed:(NSString *)subject {
    [self waitFor:subject];
    XCTAssertFalse([self labelled:@" new"].exists, @"the pill\n%@", [self log]);
}

- (void)testAliveInTheBackground {
    [self leave];
    [self remove:@"log"];
    [self trigger:@"sync"];
    [self logged:@"sync run: done"];
    [self report:@"nothing new, screen"];
    [self serve:@[ @"First note", @"Second note" ]];
    [self remove:@"log"];
    [self trigger:@"sync"];
    [self logged:@"sync run: done"];
    // With no answer from here on, what shows came with the run.
    [self write:@"" to:@"hang"];
    [app activate];
    [self listed:@"Second note"];
}

- (void)testLaunchedInTheBackground {
    [self launchInBackground:nil];
    [self logged:@"sync run: done"];
    XCTAssert([self times:@"headless"], @"%@", [self log]);
    [self report:@"nothing new, headless"];
    [self serve:@[ @"First note", @"Second note" ]];
    [self launchInBackground:nil];
    [self logged:@"sync run: done"];
    [self write:@"" to:@"hang"];
    [self launch];
    [self listed:@"Second note"];
}

- (void)testOpeningTakesWhatIsNew {
    [app terminate];
    [self serve:@[ @"First note", @"Second note" ]];
    [self launch];
    [self listed:@"Second note"];
    // With rows selected, and with a mail open, it waits behind the pill.
    [[self labelled:@"First note"] pressForDuration:1.0];
    [self waitFor:@"1 selected"];
    [self leave];
    [self serve:@[ @"First note", @"Second note", @"Third note" ]];
    [app activate];
    [self waitFor:@"1 selected"];
    [NSThread sleepForTimeInterval:3];
    [app.buttons[@"Clear selection"] tap];
    [self waitFor:@"1 new"];
    XCTAssertFalse([self labelled:@"Third note"].exists);
    [self launch];
    [[self waitFor:@"Second note"] tap];
    XCTAssert([app.toolbars.buttons[@"archive"] waitForExistenceWithTimeout:8]);
    [self leave];
    [self serve:@[ @"First note", @"Second note", @"Third note", @"Fourth note" ]];
    [app activate];
    [NSThread sleepForTimeInterval:3];
    [[app.navigationBars.buttons elementBoundByIndex:0] tap];
    [self waitFor:@"1 new"];
    XCTAssertFalse([self labelled:@"Fourth note"].exists);
}

- (void)testLockedKeychain {
    [self serve:@[ @"First note", @"Second note" ]];
    [self write:@"" to:@"locked"];
    [self leave];
    [self remove:@"log"];
    [self trigger:@"sync"];
    [self logged:@"sync run: keychain locked"];
    XCTAssert([self times:@" 0 requests"], @"%@", [self log]);
    // And launched by iOS, where Blood is not so much as opened.
    [self launchInBackground:nil];
    [self logged:@"sync run: keychain locked"];
    [NSThread sleepForTimeInterval:2];
    XCTAssertEqual([self times:@"http "], 0u, @"%@", [self log]);
    [self remove:@"locked"];
    [self write:@"" to:@"hang"];
    [self launch];
    [self waitFor:@"First note"];
    [app.buttons[@"Settings"].firstMatch tap];
    [self waitFor:@"ada@example.org"];
    [self waitFor:@"grace@example.org"];
}

- (void)testExpiry {
    [self serve:@[ @"First note", @"Second note" ]];
    [self write:@"" to:@"hang"];
    [self launchInBackground:nil];
    [NSThread sleepForTimeInterval:2];
    [self trigger:@"expire"];
    [self logged:@"sync run: expired"];
    [self launchInBackground:@{ @"DRAIN_RUN_LIMIT" : @"2" }];
    [self logged:@"sync run: out of time"];
    [self launch];
    [self waitFor:@"First note"];
    [self leave];
    [self remove:@"log"];
    [self trigger:@"sync"];
    [NSThread sleepForTimeInterval:1];
    [self trigger:@"expire"];
    [self logged:@"sync run: expired"];
    XCTAssertEqual([self times:@"sync run:"], 1u, @"%@", [self log]);
    [self remove:@"hang"];
    [app activate];
    [self waitFor:@"Second note"];
}

- (void)testScreenConnectsMidRun {
    [self serve:@[ @"First note", @"Second note" ]];
    [self write:@"" to:@"hang"];
    [self launch:@[] env:@{ @"DRAIN_SCENE_DELAY" : @"3" }];
    [self logged:@"sync run: screen connected"];
    [self remove:@"hang"];
    [self waitFor:@"Second note"];
    XCTAssertEqual([self times:@"sync run:"], 1u, @"%@", [self log]);
}

/// A sync whose connection is lost after coming back is asked for again.
- (void)testCutOffSync {
    [self leave];
    [self serve:@[ @"First note", @"Second note" ]];
    [self write:@"drop" to:@"hang"];
    [app activate];
    [NSThread sleepForTimeInterval:2];
    [self leave];
    [app activate];
    [NSThread sleepForTimeInterval:1];
    [self remove:@"hang"];
    [self waitFor:@"Second note"];
    XCTAssert([self times:@"error -1005"], @"%@", [self log]);
}

- (void)testArchiveAndLeave {
    [self write:@"" to:@"hang"];
    CGRect row = [self waitFor:@"First note"].frame;
    XCUICoordinate *origin = [app coordinateWithNormalizedOffset:CGVectorMake(0, 0)];
    [[origin coordinateWithOffset:CGVectorMake(40, CGRectGetMidY(row))] pressForDuration:0.05
        thenDragToCoordinate:[origin coordinateWithOffset:CGVectorMake(360, CGRectGetMidY(row))]
                withVelocity:200 thenHoldForDuration:1];
    XCTAssert([[self labelled:@"First note"] waitForNonExistenceWithTimeout:5]);
    [self leave];
    [self logged:@"leaving: still sending"];
    [self remove:@"hang"];
    [self logged:@"leaving: all sent"];
    XCTAssert([self times:@"batchModify 200"], @"%@", [self log]);
}
@end
