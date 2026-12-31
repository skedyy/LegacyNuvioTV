// NVPlayerLauncher.h
#import <UIKit/UIKit.h>

// Datos necesarios para reproducir un vídeo, sea descarga local o stream remoto
@interface NVPlayRequest : NSObject
@property (nonatomic, strong) NSURL *url;              // file:// para descargas, https:// para streams
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *itemID;          // posición en el historial (opcional)
@property (nonatomic, copy) NSString *subtitleType;    // para buscar subtítulos en addons (streams)
@property (nonatomic, copy) NSString *subtitleItemID;
@property (nonatomic, copy) NSArray *localSubtitles;   // subtítulos descargados
@property (nonatomic, copy) NSString *note;            // aviso opcional mostrado en el selector
@property (nonatomic, copy) void (^willPlay)(void);    // p. ej. registrar historial
@end

@interface NVPlayerLauncher : NSObject
// Muestra "Reproducir con": AVPlayer, VLC y Kodi
+ (void)presentChoicesFrom:(UIViewController *)host request:(NVPlayRequest *)req;
@end
