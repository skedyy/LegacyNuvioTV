// NVSubtitleSelectViewController.h
#import "NVThemedTableViewController.h"

@interface NVSubtitleSelectViewController : NVThemedTableViewController
// Se llama con el array de subtítulos elegidos (0 a 4) o nil si se cancela
@property (nonatomic, copy) void (^onDone)(NSArray *chosen);
- (instancetype)initWithSubtitles:(NSArray *)subs;
@end
