// NVVLCPlayerViewController.h
#import <UIKit/UIKit.h>

@interface NVVLCPlayerViewController : UIViewController
- (instancetype)initWithURL:(NSURL *)url title:(NSString *)title;

// Si se indica, guarda y recupera la posición en el historial local
@property (nonatomic, copy) NSString *itemID;

// Subtítulos ya descargados (@{ @"path", @"langName", @"addon", @"fmt" }). Tienen prioridad.
@property (nonatomic, copy) NSArray *localSubtitles;

// Si no hay subtítulos locales, se buscan en los addons de subtítulos con estos datos
@property (nonatomic, copy) NSString *subtitleType;
@property (nonatomic, copy) NSString *subtitleItemID;

// Si se asigna, se llama en lugar de mostrar el error de VLC. Recibe el mensaje.
// Ya se ha cerrado el reproductor cuando se llama.
@property (nonatomic, copy) void (^onFailure)(NSString *message);
@end
