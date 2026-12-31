// NVStreamsViewController.m
#import "NVStreamsViewController.h"
#import "NVHistoryStore.h"
#import "NVAddonStore.h"
#import "NVAVPlayerViewController.h"
#import "NVVLCPlayerViewController.h"
#import "NVSubtitles.h"
#import "NVSubtitleSelectViewController.h"
#import "NVDownloadManager.h"
#import "NVPlayerLauncher.h"

// 1 = probablemente reproduce, 0 = desconocido, -1 = probablemente no
static NSInteger NVPlayability(NSString *urlString, NSString *text) {
    NSString *lower = [text lowercaseString];
    for (NSString *bad in @[@"hevc", @"x265", @"h265", @"h.265", @"av1",
                            @"hdr", @"dolby vision", @"2160", @"4k"]) {
        if ([lower rangeOfString:bad].location != NSNotFound) return -1;
    }
    NSString *path = [[[NSURL URLWithString:urlString] path] lowercaseString] ?: @"";
    if ([path hasSuffix:@".mkv"] || [path hasSuffix:@".avi"] || [path hasSuffix:@".webm"]) return -1;
    if ([path hasSuffix:@".mp4"] || [path hasSuffix:@".m4v"] ||
        [path hasSuffix:@".mov"] || [path hasSuffix:@".m3u8"]) return 1;
    return 0;
}

static NSString *NVOneLine(id v) {
    if (![v isKindOfClass:[NSString class]]) return @"";
    NSString *s = [(NSString *)v stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    s = [s stringByReplacingOccurrencesOfString:@"\n" withString:@" · "];
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

@interface NVStreamsViewController ()
@property (nonatomic, copy) NSString *type;
@property (nonatomic, copy) NSString *itemID;
@property (nonatomic, strong) NSMutableArray *streams;
@property (nonatomic, assign) NSInteger pending;
@property (nonatomic, assign) NSInteger skipped;
@property (nonatomic, copy) NSString *status;
@end

@implementation NVStreamsViewController

- (instancetype)initWithType:(NSString *)type itemID:(NSString *)itemID title:(NSString *)title {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        _type = [type copy];
        _itemID = [itemID copy];
        _streams = [NSMutableArray array];
        self.title = title ?: @"Streams";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.status = @"Buscando streams…";

    UILongPressGestureRecognizer *press =
        [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                      action:@selector(streamLongPressed:)];
    [self.tableView addGestureRecognizer:press];

    [self fetchStreams];
}

#pragma mark - Fetch de Streams

- (void)fetchStreams {
    NSArray *addons = [[NVAddonStore shared] streamAddonsForType:self.type itemID:self.itemID];
    if (addons.count == 0) {
        self.status = @"Ningún addon compatible con este título.";
        [self.tableView reloadData];
        return;
    }
    self.pending = addons.count;

    NSCharacterSet *allowed = [NSCharacterSet URLPathAllowedCharacterSet];
    NSString *tp = [self.type stringByAddingPercentEncodingWithAllowedCharacters:allowed];
    NSString *ip = [self.itemID stringByAddingPercentEncodingWithAllowedCharacters:allowed];

    for (NSDictionary *a in addons) {
        NSString *addonName = a[@"name"];
        NSURL *url = [NSURL URLWithString:
            [NSString stringWithFormat:@"%@/stream/%@/%@.json", a[@"base"], tp, ip]];
        if (!url) { [self finishWithStreams:@[] skipped:0]; continue; }

        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
        req.timeoutInterval = 30;
        [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];

        [[[NSURLSession sharedSession] dataTaskWithRequest:req
            completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            NSMutableArray *parsed = [NSMutableArray array];
            NSInteger skipped = 0;

            if (!err && data && [(NSHTTPURLResponse *)resp statusCode] == 200) {
                id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                NSArray *arr = [json isKindOfClass:[NSDictionary class]] ? json[@"streams"] : nil;
                if ([arr isKindOfClass:[NSArray class]]) {
                    for (id item in arr) {
                        if (![item isKindOfClass:[NSDictionary class]]) continue;
                        NSString *u = item[@"url"];
                        BOOL direct = [u isKindOfClass:[NSString class]] &&
                                      ([u hasPrefix:@"http://"] || [u hasPrefix:@"https://"]);
                        if (!direct) { skipped++; continue; }

                        NSDictionary *hints = [item[@"behaviorHints"] isKindOfClass:[NSDictionary class]]
                                              ? item[@"behaviorHints"] : nil;
                        BOOL notWeb = [hints[@"notWebReady"] isEqual:@YES];

                        NSString *name = NVOneLine(item[@"name"]);
                        NSString *desc = NVOneLine(item[@"title"]);
                        if (desc.length == 0) desc = NVOneLine(item[@"description"]);
                        if (name.length == 0) name = addonName;

                        NSInteger p = NVPlayability(u, [NSString stringWithFormat:@"%@ %@", name, desc]);
                        if (notWeb) p = -1;

                        [parsed addObject:@{ @"url": u, @"name": name,
                                             @"detail": [NSString stringWithFormat:@"%@ — %@", addonName, desc],
                                             @"p": @(p) }];
                    }
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                [self finishWithStreams:parsed skipped:skipped];
            });
        }] resume];
    }
}

- (void)finishWithStreams:(NSArray *)parsed skipped:(NSInteger)skipped {
    [self.streams addObjectsFromArray:parsed];
    [self.streams sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSInteger pa = [a[@"p"] integerValue], pb = [b[@"p"] integerValue];
        if (pa > pb) return NSOrderedAscending;
        if (pa < pb) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    self.skipped += skipped;
    self.pending--;
    if (self.pending <= 0 && self.streams.count == 0) {
        self.status = self.skipped > 0
            ? @"Sin streams reproducibles (solo había P2P o sin URL directa)."
            : @"Sin resultados.";
    }
    [self.tableView reloadData];
}

#pragma mark - Table View

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return self.streams.count > 0 ? self.streams.count : 1;
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    return self.streams.count > 0 ? 64 : 44;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    static NSString *cid = @"streamCell";
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
        cell.detailTextLabel.numberOfLines = 2;
    }
    if (self.streams.count == 0) {
        cell.textLabel.text = self.status;
        cell.textLabel.numberOfLines = 0;
        cell.detailTextLabel.text = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    NSDictionary *s = self.streams[ip.row];
    NSInteger p = [s[@"p"] integerValue];
    NSString *mark = p > 0 ? @"✓" : (p < 0 ? @"✗" : @"?");
    cell.textLabel.numberOfLines = 1;
    cell.textLabel.text = [NSString stringWithFormat:@"%@ %@", mark, s[@"name"]];
    cell.detailTextLabel.text = s[@"detail"];
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (self.streams.count == 0) return;

    NSDictionary *s = self.streams[ip.row];
    NSURL *url = [NSURL URLWithString:s[@"url"]];
    if (!url) return;

    NVPlayRequest *req = [[NVPlayRequest alloc] init];
    req.url = url;
    req.title = self.title;
    req.itemID = self.itemID;
    req.subtitleType = self.type;
    req.subtitleItemID = self.itemID;
    req.note = ([s[@"p"] integerValue] < 0)
        ? @"Este archivo puede ir a tirones en este iPad (4K, HEVC o HDR)."
        : nil;
    req.willPlay = ^{ [self recordHistory]; };

    [NVPlayerLauncher presentChoicesFrom:self request:req];
}

#pragma mark - Selección de motor


- (void)recordHistory {
    if (!self.historyMeta) return;
    [[NVHistoryStore shared] recordStartWithMeta:self.historyMeta
                                          itemID:self.itemID
                                          season:self.season
                                         episode:self.episode];
}


#pragma mark - Descargas desde la lista de streams

- (void)streamLongPressed:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan || self.streams.count == 0) return;
    NSIndexPath *ip = [self.tableView indexPathForRowAtPoint:[g locationInView:self.tableView]];
    if (!ip || ip.row >= (NSInteger)self.streams.count) return;

    NSString *url = self.streams[ip.row][@"url"];
    [[NVDownloadManager shared] probeURL:url completion:^(NSError *error, NSString *ext) {
        if (error) {
            UIAlertController *bad = [UIAlertController alertControllerWithTitle:@"No descargable"
                                                                         message:error.localizedDescription
                                                                  preferredStyle:UIAlertControllerStyleAlert];
            [bad addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:bad animated:YES completion:nil];
            return;
        }

        UIAlertController *a =
            [UIAlertController alertControllerWithTitle:@"Descargar"
                                                message:[NSString stringWithFormat:@"¿Cómo quieres descargar «%@» para verlo sin conexión?", self.title]
                                         preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];
        [a addAction:[UIAlertAction actionWithTitle:@"Solo vídeo" style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *act) {
            [self startDownloadURL:url ext:ext withSubtitles:NO];
        }]];
        [a addAction:[UIAlertAction actionWithTitle:@"Vídeo y subtítulos" style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *act) {
            [self startDownloadURL:url ext:ext withSubtitles:YES];
        }]];
        [self presentViewController:a animated:YES completion:nil];
    }];
}

- (void)startDownloadURL:(NSString *)url ext:(NSString *)ext withSubtitles:(BOOL)withSubs {
    [[NVDownloadManager shared] startDownloadWithURL:url
                                                 ext:ext
                                              itemID:self.itemID
                                               title:self.title
                                                meta:self.historyMeta
                                              season:self.season
                                             episode:self.episode
                                          completion:^(NSError *err) {
        if (err) {
            UIAlertController *e = [UIAlertController alertControllerWithTitle:@"No se pudo descargar"
                                                                       message:err.localizedDescription
                                                                preferredStyle:UIAlertControllerStyleAlert];
            [e addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:e animated:YES completion:nil];
            return;
        }
        if (!withSubs) return;

        [NVSubtitles fetchForType:self.type itemID:self.itemID completion:^(NSArray *subs) {
            [self presentSubtitlePickerFor:subs];
        }];
    }];
}

- (void)presentSubtitlePickerFor:(NSArray *)subs {
    NSString *itemID = self.itemID;
    NVSubtitleSelectViewController *p = [[NVSubtitleSelectViewController alloc] initWithSubtitles:subs];
    p.onDone = ^(NSArray *chosen) {
        if (chosen.count == 0) return;
        [[NVDownloadManager shared] addSubtitles:chosen forItemID:itemID];
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:p];
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    [self presentViewController:nav animated:YES completion:nil];
}

@end
