#import <Foundation/Foundation.h>

@interface NVSyncEngine : NSObject
+ (instancetype)shared;
- (void)start;     // llamar una vez al arrancar la app
- (void)syncNow;   // descarga y sube lo que esté activado en Ajustes
- (void)setWatched:(BOOL)watched metaID:(NSString *)cid type:(NSString *)type
             title:(NSString *)title season:(NSNumber *)season episode:(NSNumber *)episode
            itemID:(NSString *)itemID;
- (void)libraryChangedLocally;

@end
