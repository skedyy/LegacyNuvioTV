#import <Foundation/Foundation.h>

@interface NVSubtitles : NSObject
// Consulta todos los addons de subtítulos. completion en el hilo principal.
// Cada elemento: @{ @"url", @"lang", @"langName", @"addon", @"fmt" }
+ (void)fetchForType:(NSString *)type itemID:(NSString *)itemID
          completion:(void (^)(NSArray *subs))completion;
// Descarga a un archivo temporal. completion en el hilo principal.
+ (void)downloadURL:(NSString *)url
         completion:(void (^)(NSData *data, NSString *path, NSError *error))completion;
// Solo SRT y VTT. Cada cue: @{ @"s", @"e", @"t" }
+ (NSArray *)parseCuesFromData:(NSData *)data;
+ (NSString *)textAtTime:(double)t cues:(NSArray *)cues;
@end
