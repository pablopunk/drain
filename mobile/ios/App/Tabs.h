#import <UIKit/UIKit.h>

@interface DrainTabs : UIScrollView
@property(nonatomic, copy) void (^picked)(NSInteger);
/// A category's tab, held and dropped somewhere else. All and Later, the first two, stay put.
@property(nonatomic, copy) void (^reordered)(NSInteger from, NSInteger to);
/// The text size changed, and with it `height`.
@property(nonatomic, copy) void (^grew)(void);
- (CGFloat)height;
- (void)show:(NSArray<NSString *> *)names selected:(NSInteger)selected;
@end
