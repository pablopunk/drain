#import <UIKit/UIKit.h>

@interface DrainTabs : UIScrollView
@property(nonatomic, copy) void (^picked)(NSInteger);
/// The text size changed, and with it `height`.
@property(nonatomic, copy) void (^grew)(void);
- (CGFloat)height;
- (void)show:(NSArray<NSString *> *)names selected:(NSInteger)selected;
@end
