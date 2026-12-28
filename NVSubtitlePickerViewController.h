#import "NVThemedTableViewController.h"
#import <UIKit/UIKit.h>

@interface NVSubtitlePickerViewController : NVThemedTableViewController
// sub = nil significa "quitar subtítulos externos". Se llama tras cerrar el selector.
@property (nonatomic, copy) void (^onPick)(NSDictionary *sub);
- (instancetype)initWithSubtitles:(NSArray *)subs;
@end
