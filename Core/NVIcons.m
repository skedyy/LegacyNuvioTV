#import "NVIcons.h"

@implementation NVIcons

+ (UIImage *)draw:(void (^)(CGContextRef ctx))block {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(30, 30), NO, 0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetStrokeColorWithColor(ctx, [UIColor blackColor].CGColor);
    CGContextSetLineWidth(ctx, 2);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    block(ctx);
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

+ (UIImage *)home {
    return [self draw:^(CGContextRef c) {
        CGContextMoveToPoint(c, 4, 15);  CGContextAddLineToPoint(c, 15, 5);  CGContextAddLineToPoint(c, 26, 15);
        CGContextMoveToPoint(c, 7, 13);  CGContextAddLineToPoint(c, 7, 25);
        CGContextAddLineToPoint(c, 23, 25); CGContextAddLineToPoint(c, 23, 13);
        CGContextMoveToPoint(c, 12, 25); CGContextAddLineToPoint(c, 12, 18);
        CGContextAddLineToPoint(c, 18, 18); CGContextAddLineToPoint(c, 18, 25);
        CGContextStrokePath(c);
    }];
}

+ (UIImage *)search {
    return [self draw:^(CGContextRef c) {
        CGContextStrokeEllipseInRect(c, CGRectMake(5, 5, 15, 15));
        CGContextMoveToPoint(c, 18, 18);
        CGContextAddLineToPoint(c, 26, 26);
        CGContextStrokePath(c);
    }];
}

+ (UIImage *)history {
    return [self draw:^(CGContextRef c) {
        CGContextStrokeEllipseInRect(c, CGRectMake(4, 4, 22, 22));
        CGContextMoveToPoint(c, 15, 9);
        CGContextAddLineToPoint(c, 15, 15);
        CGContextAddLineToPoint(c, 20, 18);
        CGContextStrokePath(c);
    }];
}

+ (UIImage *)addons {
    return [self draw:^(CGContextRef c) {
        UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(5, 5, 20, 20) cornerRadius:4];
        CGContextAddPath(c, p.CGPath);
        CGContextMoveToPoint(c, 15, 10); CGContextAddLineToPoint(c, 15, 20);
        CGContextMoveToPoint(c, 10, 15); CGContextAddLineToPoint(c, 20, 15);
        CGContextStrokePath(c);
    }];
}

@end
