#import "NVTheme.h"

static BOOL NVBrightnessBelow(UIColor *c, CGFloat limit) {
    if (!c) return YES;
    CGColorRef ref = c.CGColor;
    size_t n = CGColorGetNumberOfComponents(ref);
    const CGFloat *comp = CGColorGetComponents(ref);
    if (n < 2) return YES;
    CGFloat sum = 0;
    for (size_t i = 0; i < n - 1; i++) sum += comp[i];
    return (sum / (n - 1)) < limit;
}

@implementation NVTheme

+ (UIColor *)background    { return [UIColor colorWithRed:0.07 green:0.07 blue:0.09 alpha:1]; }
+ (UIColor *)card          { return [UIColor colorWithRed:0.12 green:0.12 blue:0.15 alpha:1]; }
+ (UIColor *)bar           { return [UIColor colorWithRed:0.05 green:0.05 blue:0.07 alpha:1]; }
+ (UIColor *)accent        { return [UIColor colorWithRed:0.91 green:0.27 blue:0.30 alpha:1]; }
+ (UIColor *)secondaryText { return [UIColor colorWithWhite:0.62 alpha:1]; }
+ (UIColor *)separator     { return [UIColor colorWithWhite:0.22 alpha:1]; }

+ (void)applyAppearance {
    UINavigationBar *nb = [UINavigationBar appearance];
    nb.barStyle = UIBarStyleBlack;
    nb.translucent = NO;
    nb.barTintColor = [self bar];
    nb.tintColor = [self accent];
    nb.titleTextAttributes = @{ NSForegroundColorAttributeName: [UIColor whiteColor] };

    UITabBar *tb = [UITabBar appearance];
    tb.translucent = NO;
    tb.barTintColor = [self bar];
    tb.tintColor = [self accent];
}

+ (void)styleTableView:(UITableView *)tv {
    tv.backgroundView = nil;
    tv.backgroundColor = [self background];
    tv.separatorColor = [self separator];
}

+ (void)styleCell:(UITableViewCell *)cell {
    cell.backgroundColor = [self card];
    UIView *sel = [[UIView alloc] init];
    sel.backgroundColor = [UIColor colorWithWhite:1 alpha:0.10];
    cell.selectedBackgroundView = sel;
    if (cell.textLabel && NVBrightnessBelow(cell.textLabel.textColor, 0.25)) {
        cell.textLabel.textColor = [UIColor whiteColor];
    }
    if (cell.detailTextLabel && NVBrightnessBelow(cell.detailTextLabel.textColor, 0.75)) {
        cell.detailTextLabel.textColor = [self secondaryText];
    }
}

@end
