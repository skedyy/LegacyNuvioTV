// NVDownloadsViewController.m
#import "NVDownloadsViewController.h"
#import "NVDownloadManager.h"
#import "NVAVPlayerViewController.h"
#import "NVTheme.h"
#import "NVVLCPlayerViewController.h"
#import <UIKit/UIKit.h>
#import "NVKodiLauncher.h"
#import "NVPlayerLauncher.h"
#import "NVHistoryStore.h"

@interface NVDownloadsViewController ()
@property (nonatomic, strong) NSArray *items;
@end

@implementation NVDownloadsViewController

- (void)testKodiTapped {
    NSString *path = @"/var/mobile/Library/Application Support/NVDownloads/tt15975122_2_1.ts";
    NSString *encoded = [path stringByAddingPercentEncodingWithAllowedCharacters:
                         [NSCharacterSet URLQueryAllowedCharacterSet]];
    NSURL *kodiURL = [NSURL URLWithString:
                      [NSString stringWithFormat:@"kodi://play/?file=%@", encoded]];
    BOOL ok = [[UIApplication sharedApplication] openURL:kodiURL];
    NSLog(@"[NVKodi] openURL=%d url=%@", ok, kodiURL.absoluteString);
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor = [NVTheme background];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(reload)
                                                 name:NVDownloadsChangedNotification
                                               object:nil];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Kodi" style:UIBarButtonItemStylePlain
                                        target:self action:@selector(testKodiTapped)];
    [self reload];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reload];
}

- (void)reload {
    self.items = [[NVDownloadManager shared] items];
    [self.tableView reloadData];
}

#pragma mark - Textos

- (NSString *)mbText:(NSNumber *)bytes {
    return [NSString stringWithFormat:@"%.1f MB", bytes.doubleValue / 1048576.0];
}

- (NSString *)subtitleFor:(NSDictionary *)it {
    NSString *state = it[@"state"];
    if ([state isEqualToString:@"completed"]) {
        return [NSString stringWithFormat:@"Lista · %@", [self mbText:it[@"received"]]];
    }
    if ([state isEqualToString:@"downloading"]) {
        NSNumber *total = it[@"total"];
        if (total.longLongValue > 0) {
            return [NSString stringWithFormat:@"Descargando… %@ / %@",
                    [self mbText:it[@"received"]], [self mbText:total]];
        }
        return [NSString stringWithFormat:@"Descargando… %@", [self mbText:it[@"received"]]];
    }
    return @"Error. Desliza para borrar y vuelve a descargar.";
}

#pragma mark - Tabla

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return self.items.count > 0 ? self.items.count : 1;
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    return self.items.count > 0 ? 72 : 60;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (self.items.count == 0) {
        static NSString *eid = @"emptyDL";
        UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:eid];
        if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:eid];
        c.textLabel.text = @"No hay descargas. Mantén pulsado un stream directo (.mp4) en la lista de streams para descargarlo.";
        c.textLabel.numberOfLines = 0;
        c.textLabel.textColor = [NVTheme secondaryText];
        c.backgroundColor = [NVTheme background];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }

    static NSString *cid = @"dlRow";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:cid];
    if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];

    NSDictionary *it = self.items[ip.row];
    BOOL done = [it[@"state"] isEqualToString:@"completed"];
    c.backgroundColor = [NVTheme card];
    c.textLabel.text = it[@"title"];
    c.textLabel.textColor = [UIColor whiteColor];
    c.detailTextLabel.text = [self subtitleFor:it];
    c.detailTextLabel.textColor = [NVTheme secondaryText];
    c.accessoryType = done ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    c.selectionStyle = done ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (self.items.count == 0) return;

    NSDictionary *it = self.items[ip.row];
    NSString *itemID = it[@"itemID"];
    NSURL *file = [[NVDownloadManager shared] playableFileURLForID:itemID];
    if (!file) return;   // todavía no está completa

    NVPlayRequest *req = [[NVPlayRequest alloc] init];
    req.url = file;
    req.title = it[@"title"];
    req.itemID = itemID;
    req.localSubtitles = [[NVDownloadManager shared] localSubtitlesForID:itemID];
    req.willPlay = ^{
        NSMutableDictionary *meta = [NSMutableDictionary dictionary];
        meta[@"id"] = it[@"metaID"] ?: itemID;
        meta[@"type"] = it[@"type"] ?: (it[@"season"] ? @"series" : @"movie");
        meta[@"name"] = it[@"name"] ?: it[@"title"] ?: @"";
        if (it[@"poster"]) meta[@"poster"] = it[@"poster"];
        [[NVHistoryStore shared] recordStartWithMeta:meta
                                              itemID:itemID
                                              season:it[@"season"]
                                             episode:it[@"episode"]];
    };
    [NVPlayerLauncher presentChoicesFrom:self request:req];
}

- (void)showAlertTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title
                                                               message:message
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip {
    return self.items.count > 0;
}

- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style
                                      forRowAtIndexPath:(NSIndexPath *)ip {
    if (style != UITableViewCellEditingStyleDelete || self.items.count == 0) return;
    // Solo borra el archivo local (o cancela la descarga). No afecta a la cuenta de Nuvio.
    [[NVDownloadManager shared] removeItemID:self.items[ip.row][@"itemID"]];
}

@end
