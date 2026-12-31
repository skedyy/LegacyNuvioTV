#import "NVLocalization.h"
#import "NVHistoryViewController.h"
#import "NVHistoryStore.h"
#import "NVDetailViewController.h"
#import "NVImageLoader.h"
#import "NVMediaRowCell.h"
#import "NVTheme.h"

@interface NVHistoryViewController ()
@property (nonatomic, strong) NSArray *entries;
@property (nonatomic, strong) NSDateFormatter *dateFormatter;
@end

@implementation NVHistoryViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = NVL(@"history.title");
    self.entries = @[];
    self.dateFormatter = [[NSDateFormatter alloc] init];
    self.dateFormatter.dateStyle = NSDateFormatterMediumStyle;
    self.dateFormatter.timeStyle = NSDateFormatterShortStyle;
    self.dateFormatter.doesRelativeDateFormatting = YES;

    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:NVL(@"history.clear_all") style:UIBarButtonItemStylePlain
                                        target:self action:@selector(clearTapped)];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.entries = [[NVHistoryStore shared] entries];
    self.navigationItem.rightBarButtonItem.enabled = self.entries.count > 0;
    [self.tableView reloadData];
}

- (void)clearTapped {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:NVL(@"history.clear_title")
                                                               message:NVL(@"history.clear_message")
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Borrar" style:UIAlertActionStyleDestructive
                                        handler:^(UIAlertAction *x) {
        [[NVHistoryStore shared] clearAll];
        self.entries = @[];
        self.navigationItem.rightBarButtonItem.enabled = NO;
        [self.tableView reloadData];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark - Tabla

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return self.entries.count > 0 ? self.entries.count : 1;
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    return self.entries.count > 0 ? 96 : 60;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (self.entries.count == 0) {
        static NSString *eid = @"emptyHist";
        UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:eid];
        if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:eid];
        c.textLabel.text = NVL(@"history.empty");
        c.textLabel.textColor = [NVTheme secondaryText];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }

    static NSString *cid = @"histRow";
    NVMediaRowCell *cell = [tv dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[NVMediaRowCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid];
        cell.thumbWidth = 56;
    }
    NSDictionary *e = self.entries[ip.row];
    cell.titleLabel.text = e[@"name"];

    NSMutableArray *parts = [NSMutableArray array];
    if ([e[@"type"] isEqual:@"series"] && e[@"season"] && e[@"episode"]) {
        [parts addObject:[NSString stringWithFormat:@"T%ld E%ld", (long)[e[@"season"] integerValue],
                          (long)[e[@"episode"] integerValue]]];
    } else {
        [parts addObject:[e[@"type"] isEqual:@"movie"] ? @"Película" : @"Serie"];
    }
    NSDictionary *p = e[@"itemID"] ? [[NVHistoryStore shared] progressForItemID:e[@"itemID"]] : nil;
    if (p && [p[@"watched"] boolValue]) {
        [parts addObject:@"✓ Visto"];
    } else if (p && [p[@"pos"] doubleValue] > 20) {
        [parts addObject:[NSString stringWithFormat:@"%@ / %@",
                          [NVHistoryStore clock:[p[@"pos"] doubleValue]],
                          [NVHistoryStore clock:[p[@"dur"] doubleValue]]]];
        double dur = [p[@"dur"] doubleValue];
        cell.progress = dur > 0 ? [p[@"pos"] doubleValue] / dur : 0;
    }
    NSDate *d = [NSDate dateWithTimeIntervalSince1970:[e[@"ts"] doubleValue]];
    [parts addObject:[self.dateFormatter stringFromDate:d]];
    cell.subLabel.text = [parts componentsJoinedByString:@" · "];

    NSString *poster = e[@"poster"];
    cell.imageKey = poster;
    UIImage *cached = [NVImageLoader cachedPoster:poster size:@"small"];
    if (cached) {
        cell.thumb.image = cached;
    } else if ([poster isKindOfClass:[NSString class]]) {
        [NVImageLoader loadPoster:poster size:@"small" completion:^(UIImage *img) {
            if ([poster isEqual:cell.imageKey]) cell.thumb.image = img;
        }];
    }
    return cell;
}

- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip {
    return self.entries.count > 0;
}

- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style
                                      forRowAtIndexPath:(NSIndexPath *)ip {
    if (style != UITableViewCellEditingStyleDelete || self.entries.count == 0) return;
    [[NVHistoryStore shared] removeEntryAtIndex:ip.row];
    self.entries = [[NVHistoryStore shared] entries];
    if (self.entries.count > 0) {
        [tv deleteRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationLeft];
    } else {
        self.navigationItem.rightBarButtonItem.enabled = NO;
        [tv reloadData];
    }
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (self.entries.count == 0) return;
    NSDictionary *e = self.entries[ip.row];
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    m[@"id"] = e[@"id"];
    m[@"type"] = e[@"type"];
    m[@"name"] = e[@"name"] ?: @"";
    if (e[@"poster"]) m[@"poster"] = e[@"poster"];
    if (e[@"_base"]) m[@"_base"] = e[@"_base"];
    NVDetailViewController *vc = [[NVDetailViewController alloc] initWithMeta:m];
    [self.navigationController pushViewController:vc animated:YES];
}

@end
