#import <Foundation/Foundation.h>
#import <CoreImage/CoreImage.h>

@interface NVSubtitleRenderer : NSObject
// Devuelve el texto dibujado como CIImage del tamaño del frame (fondo transparente).
// nil si no hay texto. Thread-safe: solo usa CoreGraphics y CoreText.
+ (CIImage *)imageForText:(NSString *)text frameSize:(CGSize)size;
@end
