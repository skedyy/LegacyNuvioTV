#import <Foundation/Foundation.h>

@interface NVHistoryStore : NSObject
+ (instancetype)shared;
@property (nonatomic, readonly) NSUInteger revision;

// Se llama al empezar a reproducir. meta: id, type, name, poster, _base
- (void)recordStartWithMeta:(NSDictionary *)meta itemID:(NSString *)itemID
                     season:(NSNumber *)season episode:(NSNumber *)episode;
- (void)updatePosition:(double)pos duration:(double)dur forItemID:(NSString *)itemID;

// 0 si no hay que reanudar
- (double)resumePositionForItemID:(NSString *)itemID;
// @{ @"pos", @"dur", @"watched" } o nil
- (NSDictionary *)progressForItemID:(NSString *)itemID;

- (NSArray *)entries;            // más reciente primero
- (NSArray *)unfinishedEntries;  // para "Continuar viendo"
- (NSDictionary *)entryForType:(NSString *)type metaID:(NSString *)metaID;
- (void)removeEntryAtIndex:(NSUInteger)index;
- (void)clearAll;

+ (NSString *)clock:(double)seconds;

- (void)mergeRemoteProgressForItemID:(NSString *)itemID pos:(double)pos dur:(double)dur
                              watched:(BOOL)watched ts:(NSTimeInterval)ts;
- (NSDictionary *)progressSnapshot;

- (void)setWatched:(BOOL)watched forItemID:(NSString *)itemID;
@end
