#import <UIKit/UIKit.h>

@interface NVTheme : NSObject
+ (UIColor *)background;
+ (UIColor *)card;
+ (UIColor *)bar;
+ (UIColor *)accent;
+ (UIColor *)secondaryText;
+ (UIColor *)separator;
+ (void)applyAppearance;
+ (void)styleTableView:(UITableView *)tv;
+ (void)styleCell:(UITableViewCell *)cell;
@end
