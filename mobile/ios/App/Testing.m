#import "Testing.h"

#if TARGET_OS_SIMULATOR
#import <Security/Security.h>

void DrainTestWipe(void) {
    if (![NSProcessInfo.processInfo.arguments containsObject:@"--wipe"]) return;
    SecItemDelete((__bridge CFDictionaryRef)@{
        (__bridge id)kSecClass : (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService : @"drain",
    });
    for (NSNumber *folder in @[ @(NSDocumentDirectory), @(NSCachesDirectory), @(NSApplicationSupportDirectory) ]) {
        NSString *dir = NSSearchPathForDirectoriesInDomains(folder.unsignedIntegerValue, NSUserDomainMask, YES).firstObject;
        for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil])
            [NSFileManager.defaultManager removeItemAtPath:[dir stringByAppendingPathComponent:name] error:nil];
    }
}

static NSString *log_path(void) { return NSProcessInfo.processInfo.environment[@"DRAIN_NET_STUB"]; }

@interface DrainStub : NSURLProtocol
@end
@implementation DrainStub
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }

- (NSString *)body {
    NSInputStream *in = self.request.HTTPBodyStream;
    if (!in) return [[NSString alloc] initWithData:self.request.HTTPBody ?: NSData.data encoding:NSUTF8StringEncoding];
    NSMutableData *all = [NSMutableData data];
    uint8_t some[1024];
    [in open];
    for (NSInteger n; (n = [in read:some maxLength:sizeof some]) > 0;) [all appendBytes:some length:n];
    [in close];
    return [[NSString alloc] initWithData:all encoding:NSUTF8StringEncoding];
}

- (void)startLoading {
    NSString *path = self.request.URL.path;
    NSString *reply = @"{}";
    // The made-up tokens end in the account's name, which the access token carries on.
    NSString *who = @"";
    if ([path hasSuffix:@"/token"]) {
        for (NSString *pair in [[self body] componentsSeparatedByString:@"&"]) {
            if ([pair hasPrefix:@"refresh_token="]) who = [pair componentsSeparatedByString:@"-"].lastObject;
            if (![pair hasPrefix:@"client_id="]) continue;
            NSString *line = [[pair substringFromIndex:10] stringByAppendingString:@"\n"];
            NSString *before = [NSString stringWithContentsOfFile:log_path() encoding:NSUTF8StringEncoding error:nil] ?: @"";
            [[before stringByAppendingString:line] writeToFile:log_path() atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
        reply = [NSString stringWithFormat:@"{\"access_token\":\"test-%@\",\"expires_in\":3600}", who];
    } else if ([path hasSuffix:@"/profile"]) {
        who = [[self.request valueForHTTPHeaderField:@"Authorization"] componentsSeparatedByString:@"-"].lastObject;
        reply = [NSString stringWithFormat:@"{\"emailAddress\":\"%@@example.org\",\"historyId\":\"1\"}", who];
    }
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:200 HTTPVersion:@"HTTP/1.1" headerFields:nil];
    [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:[reply dataUsingEncoding:NSUTF8StringEncoding]];
    [self.client URLProtocolDidFinishLoading:self];
}
- (void)stopLoading {}
@end

void DrainTestNet(NSURLSessionConfiguration *configuration) {
    if (log_path()) configuration.protocolClasses = @[ DrainStub.class ];
}
#endif
