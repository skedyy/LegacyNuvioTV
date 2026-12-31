// NVDownloadManager.h
#import <Foundation/Foundation.h>

extern NSString *const NVDownloadsChangedNotification;

@interface NVDownloadManager : NSObject <NSURLSessionDownloadDelegate>
+ (instancetype)shared;

// Lee el tipo de contenido. done en la cola principal: ext "mp4", "m4v", "mov", "mkv" o "m3u8".
- (void)probeURL:(NSString *)url completion:(void (^)(NSError *error, NSString *ext))done;

// Inicia la descarga. Para m3u8 lee el playlist antes (puede tardar unos segundos).
// done en la cola principal: error nil si la descarga arrancó.
- (void)startDownloadWithURL:(NSString *)url
                         ext:(NSString *)ext
                      itemID:(NSString *)itemID
                       title:(NSString *)title
                        meta:(NSDictionary *)meta      // id, type, name, poster
                      season:(NSNumber *)season
                     episode:(NSNumber *)episode
                  completion:(void (^)(NSError *error))done;

// Copias de los registros, más recientes primero
- (NSArray *)items;
- (NSDictionary *)itemForID:(NSString *)itemID;

// URL local solo si la descarga está completa y el archivo existe
- (NSURL *)playableFileURLForID:(NSString *)itemID;

// Cancela si está en curso y borra los archivos locales. No toca nada en la nube.
- (void)removeItemID:(NSString *)itemID;

// Llamado desde NVAppDelegate al despertar la app por la sesión de background
- (void)handleEventsForBackgroundSession:(void (^)(void))completionHandler;

// Subtítulos externos descargados junto al vídeo
- (void)addSubtitles:(NSArray *)subs forItemID:(NSString *)itemID;
- (NSArray *)localSubtitlesForID:(NSString *)itemID;
@end
