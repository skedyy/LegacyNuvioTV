// NVKodiLauncher.h
#import <Foundation/Foundation.h>

@interface NVKodiLauncher : NSObject
// YES si iOS puede abrir kodi:// (Kodi está instalado)
+ (BOOL)isKodiInstalled;

// Abre Kodi y reproduce el archivo. Si startSeconds > 0, salta a esa posición al empezar.
// done en la cola principal: error nil si Kodi aceptó la reproducción.
+ (void)playLocalFile:(NSString *)path
         startSeconds:(double)startSeconds
           completion:(void (^)(NSError *error))done;

// Compatibilidad: igual que playLocalFile:startSeconds: con 0
+ (void)playLocalFile:(NSString *)path completion:(void (^)(NSError *error))done;

// Guarda la sesión de Kodi para registrar su progreso al volver a la app
+ (void)beginTrackingItemID:(NSString *)itemID;
@end
