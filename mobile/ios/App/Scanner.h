// Moving accounts between devices. The full-screen camera that reads the other one's codes: what it
// sees goes to Blood (`DrainScanned`), which says how far it is and when to stop. And the screen
// that shows this phone's codes, one at a time as Blood says.
#import <UIKit/UIKit.h>

void DrainScan(UIViewController *over);
/// `got` of `total` parts, and a `note` about the last code.
void DrainScanState(NSDictionary *state);
void DrainScanDone(void);

/// Puts up `code` (`at`, `total`, `side`, `dark`), presenting the screen over `over` if needed.
void DrainCodes(UIViewController *over, NSDictionary *code);
void DrainCodesDone(void);
