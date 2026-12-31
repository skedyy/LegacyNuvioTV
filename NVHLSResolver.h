// NVHLSResolver.h
#import <Foundation/Foundation.h>

// Convierte un HLS VOD en un plan de descarga de segmentos MPEG-TS, en orden.
@interface NVHLSResolver : NSObject
// done en la cola principal. plan: @{ @"segments" (NSArray de URLs), @"bytes" (estimado),
// @"subs" (NSArray de @{ @"url", @"lang", @"name" }, subtítulos HLS integrados) }
+ (void)resolveURL:(NSString *)url completion:(void (^)(NSError *error, NSDictionary *plan))done;
@end
