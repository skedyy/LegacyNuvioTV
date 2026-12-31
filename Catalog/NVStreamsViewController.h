#import "NVThemedTableViewController.h"

@interface NVStreamsViewController : NVThemedTableViewController
- (instancetype)initWithType:(NSString *)type itemID:(NSString *)itemID title:(NSString *)title;
// Para el historial y el progreso (id, type, name, poster, _base de la película o serie)
@property (nonatomic, strong) NSDictionary *historyMeta;
@property (nonatomic, strong) NSNumber *season;
@property (nonatomic, strong) NSNumber *episode;
@end
