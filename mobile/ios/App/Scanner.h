// The full-screen camera that reads the desktop's codes. What it sees goes to Blood
// (`DrainScanned`), which says how far it is and when to stop.
#import <UIKit/UIKit.h>

void DrainScan(UIViewController *over);
/// `got` of `total` parts, and a `note` about the last code.
void DrainScanState(NSDictionary *state);
void DrainScanDone(void);
