#import <UIKit/UIKit.h>

@interface NVImageLoader : NSObject
// size: @"small", @"medium" o @"large"
+ (UIImage *)cachedPoster:(NSString *)poster size:(NSString *)size;
+ (void)loadPoster:(NSString *)poster size:(NSString *)size completion:(void (^)(UIImage *image))completion;
// Compatibilidad (tamaño small)
+ (UIImage *)cachedPoster:(NSString *)poster;
+ (void)loadPoster:(NSString *)poster completion:(void (^)(UIImage *image))completion;
// Cualquier URL (miniaturas de episodios). completion en el hilo principal solo si carga.
+ (UIImage *)cachedURL:(NSString *)url;
+ (void)loadURL:(NSString *)url completion:(void (^)(UIImage *image))completion;
@end
