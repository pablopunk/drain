#import "Keychain.h"
#import "Platform.h"
#import "Testing.h"

static NSDictionary *everyItem(void) {
    return @{ (__bridge id)kSecClass : (__bridge id)kSecClassGenericPassword, (__bridge id)kSecAttrService : @"drain" };
}

NSMutableDictionary *DrainKeychainItem(NSString *account) {
    NSMutableDictionary *item = [everyItem() mutableCopy];
    item[(__bridge id)kSecAttrAccount] = account;
    return item;
}

OSStatus DrainKeychainRead(NSDictionary *query, CFTypeRef *found) {
#if TARGET_OS_SIMULATOR
    if (DrainTestLocked()) return errSecInteractionNotAllowed;
#endif
    return SecItemCopyMatching((__bridge CFDictionaryRef)query, found);
}

DrainKeychain DrainKeychainState(void) {
    NSMutableDictionary *all = [everyItem() mutableCopy];
    all[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitAll;
    all[(__bridge id)kSecReturnAttributes] = @YES;
    CFTypeRef found = NULL;
    OSStatus status = DrainKeychainRead(all, &found);
    if (status == errSecItemNotFound) return DrainSignedOut;
    if (status != errSecSuccess) return DrainLocked;
    BOOL account = NO;
    for (NSDictionary *item in (NSArray *)CFBridgingRelease(found)) {
        NSString *name = item[(__bridge id)kSecAttrAccount];
        NSMutableDictionary *one = DrainKeychainItem(name);
        one[(__bridge id)kSecReturnData] = @YES;
        CFTypeRef data = NULL;
        if (DrainKeychainRead(one, &data) != errSecSuccess) return DrainLocked;
        CFRelease(data);
        account = account || [name hasPrefix:@"gmail"];
    }
    return account ? DrainSignedIn : DrainSignedOut;
}

void DrainKeychainMigrate(void) {
    NSMutableDictionary *old = [everyItem() mutableCopy];
    old[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly;
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)old, (__bridge CFDictionaryRef)@{
        (__bridge id)kSecAttrAccessible : (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    });
    if (status == errSecSuccess) DrainLog(@"keychain: sign-ins moved");
    else if (status != errSecItemNotFound) DrainLog([NSString stringWithFormat:@"keychain move %d", (int)status]);
}
