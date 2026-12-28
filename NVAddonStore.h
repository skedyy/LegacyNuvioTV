#import <Foundation/Foundation.h>

@interface NVAddonStore : NSObject
+ (instancetype)shared;

// Cada elemento: @{ @"base", @"name", @"id", @"version" }
@property (nonatomic, readonly) NSArray *addons;
// Sube cada vez que se añade o quita un addon
@property (nonatomic, readonly) NSUInteger revision;

- (void)addAddonFromString:(NSString *)input completion:(void (^)(NSError *error))completion;
- (void)removeAddonAtIndex:(NSUInteger)index;

// Descarga los manifests de todos los addons (en memoria)
- (void)loadManifests:(void (^)(void))completion;
// @{ @"base", @"addon", @"type", @"id", @"name" }
- (NSArray *)catalogEntries;
// Addons cuyo manifest soporta "stream" para ese tipo e id
- (NSArray *)streamAddonsForType:(NSString *)type itemID:(NSString *)itemID;
// Catálogos que admiten búsqueda: @{ @"base", @"addon", @"type", @"id", @"name" }
- (NSArray *)searchCatalogEntries;
// Addons con recurso "subtitles" para ese tipo e id
- (NSArray *)subtitleAddonsForType:(NSString *)type itemID:(NSString *)itemID;

- (void)replaceAddonsWithRemote:(NSArray *)items;

@end
