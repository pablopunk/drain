// The sign-ins, under the service `drain`. Readable from the first unlock after a restart, as most
// background runs happen with the phone locked.
#import <Foundation/Foundation.h>
#import <Security/Security.h>

typedef NS_ENUM(NSInteger, DrainKeychain) { DrainSignedOut, DrainLocked, DrainSignedIn };

NSMutableDictionary *DrainKeychainItem(NSString *account);
/// `SecItemCopyMatching`, which the simulator's tests can lock.
OSStatus DrainKeychainRead(NSDictionary *query, CFTypeRef *found);
/// Whether there is an account, and whether every item can be read now.
DrainKeychain DrainKeychainState(void);
/// Moves items stored as readable only while unlocked. Nothing is found the second time.
void DrainKeychainMigrate(void);
