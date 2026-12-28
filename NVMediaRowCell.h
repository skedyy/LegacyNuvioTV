#import <UIKit/UIKit.h>

@interface NVMediaRowCell : UITableViewCell
@property (nonatomic, strong, readonly) UIImageView *thumb;
@property (nonatomic, strong, readonly) UILabel *titleLabel;
@property (nonatomic, strong, readonly) UILabel *subLabel;
@property (nonatomic, assign) CGFloat thumbWidth;   // el alto es el de la celda - 16
@property (nonatomic, assign) double progress;      // 0..1 (0 oculta la barra)
@property (nonatomic, copy) NSString *imageKey;     // para evitar imágenes cruzadas al reutilizar
@end
