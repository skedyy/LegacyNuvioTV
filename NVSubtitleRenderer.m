#import "NVSubtitleRenderer.h"
#import <CoreText/CoreText.h>
#import <MediaAccessibility/MediaAccessibility.h>

@implementation NVSubtitleRenderer

static NSCache *NVRenderCache(void) {
    static NSCache *cache = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 64;
    });
    return cache;
}

static CGColorRef NVMakeRGBA(CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGFloat comps[4] = { r, g, b, a };
    CGColorRef color = CGColorCreate(cs, comps);
    CGColorSpaceRelease(cs);
    return color;
}

// Color del texto configurado en Ajustes > Accesibilidad; blanco si no hay ninguno
static CGColorRef NVTextColor(void) {
    CGColorRef c = MACaptionAppearanceCopyForegroundColor(kMACaptionAppearanceDomainUser, NULL);
    return c ? c : NVMakeRGBA(1, 1, 1, 1);
}

+ (CIImage *)imageForText:(NSString *)text frameSize:(CGSize)size {
    if (text.length == 0 || size.width < 2 || size.height < 2) return nil;

    NSString *key = [NSString stringWithFormat:@"%.0fx%.0f|%@", size.width, size.height, text];
    CIImage *cached = [NVRenderCache() objectForKey:key];
    if (cached) return cached;

    size_t w = (size_t)size.width, h = (size_t)size.height;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs,
                                             (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return nil;
    CGContextClearRect(ctx, CGRectMake(0, 0, w, h));

    // Fuente del sistema (SF), tamaño y margen parecidos al nativo de AVPlayer
    CGFloat fontSize = round(h * 0.045);
    CTFontRef font = CTFontCreateUIFontForLanguage(kCTFontSystemFontType, fontSize, NULL);
    CGColorRef fg = NVTextColor();
    CGColorRef boxColor = NVMakeRGBA(0, 0, 0, 0.6);

    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.alignment = NSTextAlignmentCenter;
    NSDictionary *attrs = @{
        (__bridge id)kCTFontAttributeName: (__bridge id)font,
        (__bridge id)kCTForegroundColorAttributeName: (__bridge id)fg,
        NSParagraphStyleAttributeName: ps
    };
    NSAttributedString *str = [[NSAttributedString alloc] initWithString:text attributes:attrs];
    CTFramesetterRef fs = CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)str);

    CGSize fit = CTFramesetterSuggestFrameSizeWithConstraints(fs, CFRangeMake(0, str.length),
                                                              NULL, CGSizeMake(w * 0.8, h), NULL);
    CGFloat padX = h * 0.012;
    CGFloat padY = h * 0.008;
    CGFloat bottom = h * 0.05;                       // distancia del borde inferior a la caja
    CGFloat boxW = ceil(fit.width) + 2 * padX;
    CGFloat boxH = ceil(fit.height) + 2 * padY;
    CGFloat boxX = floor((w - boxW) / 2.0);
    CGFloat boxY = bottom;
    CGRect boxRect = CGRectMake(boxX, boxY, boxW, boxH);
    CGRect textRect = CGRectMake(boxX + padX, boxY + padY, ceil(fit.width), ceil(fit.height));

    // Caja de fondo con esquinas redondeadas, como el nativo
    CGPathRef boxPath = CGPathCreateWithRoundedRect(boxRect, h * 0.012, h * 0.012, NULL);
    CGContextSetFillColorWithColor(ctx, boxColor);
    CGContextAddPath(ctx, boxPath);
    CGContextFillPath(ctx);
    CGPathRelease(boxPath);

    // Texto (sin sombra, como el nativo)
    CGPathRef path = CGPathCreateWithRect(textRect, NULL);
    CTFrameRef frame = CTFramesetterCreateFrame(fs, CFRangeMake(0, str.length), path, NULL);
    CTFrameDraw(frame, ctx);

    CGImageRef cgImage = CGBitmapContextCreateImage(ctx);
    CIImage *out = [CIImage imageWithCGImage:cgImage];

    CGImageRelease(cgImage);
    CFRelease(frame);
    CGPathRelease(path);
    CFRelease(fs);
    CFRelease(font);
    CGColorRelease(fg);
    CGColorRelease(boxColor);
    CGContextRelease(ctx);

    [NVRenderCache() setObject:out forKey:key];
    return out;
}

@end
