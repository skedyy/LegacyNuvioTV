#import "NVDetailViewController.h"
#import "NVStreamsViewController.h"
#import "NVHistoryStore.h"
#import "NVImageLoader.h"
#import "NVMediaRowCell.h"
#import "NVTheme.h"
#import <QuartzCore/QuartzCore.h>
#import "NVSyncEngine.h"
#import "NVLibraryStore.h"

static NSString *const kCinemetaBase = @"https://v3-cinemeta.strem.io";

static NSString *NVStr(id v) {
    if ([v isKindOfClass:[NSString class]]) return v;
    if ([v isKindOfClass:[NSNumber class]]) return [v stringValue];
    return nil;
}

static NSInteger NVInt(id v) {
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v integerValue];
    if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) return [(NSString *)v integerValue];
    return NSIntegerMin;
}

static NSInteger NVSeasonKey(NSInteger s) { return s == 0 ? NSIntegerMax : s; }   // especiales al final

@interface NVDetailViewController () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) NSDictionary *meta;
@property (nonatomic, strong) NSDictionary *fullMeta;
@property (nonatomic, strong) NSArray *videos;
@property (nonatomic, strong) NSArray *seasons;
@property (nonatomic, strong) NSNumber *selectedSeason;
@property (nonatomic, strong) NSArray *episodes;
@property (nonatomic, assign) BOOL metaDone;
@property (nonatomic, copy) NSString *loadedPoster;
@property (nonatomic, copy) NSString *todayString;
@property (nonatomic, strong) NSDictionary *playTarget;

@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UIView *header;
@property (nonatomic, strong) UIImageView *posterView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *infoLabel;
@property (nonatomic, strong) UILabel *descLabel;
@property (nonatomic, strong) UIButton *playButton;
@property (nonatomic, strong) UIBarButtonItem *libraryItem;
@property (nonatomic, strong) UIBarButtonItem *watchedItem;
@end

@implementation NVDetailViewController

- (instancetype)initWithMeta:(NSDictionary *)meta {
    if ((self = [super init])) {
        _meta = meta;
        _videos = @[];
        _seasons = @[];
        _episodes = @[];
        NSDateFormatter *f = [[NSDateFormatter alloc] init];
        f.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
        f.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
        f.dateFormat = @"yyyy-MM-dd";
        _todayString = [f stringFromDate:[NSDate date]];
    }
    return self;
}

- (BOOL)isSeries { return [self.meta[@"type"] isEqual:@"series"]; }
- (NSString *)metaID { return NVStr(self.meta[@"id"]) ?: @""; }
- (NSString *)typeString { return NVStr(self.meta[@"type"]) ?: @"movie"; }
- (NSDictionary *)displayMeta { return self.fullMeta ?: self.meta; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [NVTheme background];
    self.title = NVStr(self.meta[@"name"]) ?: @"";

    self.libraryItem = [[UIBarButtonItem alloc] initWithTitle:@"+ Biblioteca"
                                                        style:UIBarButtonItemStylePlain
                                                       target:self
                                                       action:@selector(libraryTapped)];
    self.watchedItem = [[UIBarButtonItem alloc] initWithTitle:@"Visto"
                                                        style:UIBarButtonItemStylePlain
                                                       target:self
                                                       action:@selector(watchedTapped)];
    self.navigationItem.rightBarButtonItems = [self isSeries]
        ? @[self.libraryItem]
        : @[self.libraryItem, self.watchedItem];
    [self updateLibraryButton];
    [self updateWatchedButton];

    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    [NVTheme styleTableView:self.tableView];
    [self.view addSubview:self.tableView];
    UILongPressGestureRecognizer *press =
        [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                      action:@selector(episodeLongPressed:)];
    [self.tableView addGestureRecognizer:press];

    [self buildHeader];
    [self applyMeta];
    [self updatePlayButton];
    [self loadFullMeta];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self updatePlayButton];
    [self layoutHeader];
    [self.tableView reloadData];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutHeader];
}

#pragma mark - Cabecera

- (UILabel *)labelWithFont:(UIFont *)font color:(UIColor *)color {
    UILabel *l = [[UILabel alloc] init];
    l.numberOfLines = 0;
    l.font = font;
    l.textColor = color;
    return l;
}

- (void)buildHeader {
    UIView *h = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 300)];
    h.backgroundColor = [NVTheme background];

    self.posterView = [[UIImageView alloc] init];
    self.posterView.backgroundColor = [NVTheme card];
    self.posterView.contentMode = UIViewContentModeScaleAspectFill;
    self.posterView.clipsToBounds = YES;
    self.posterView.layer.cornerRadius = 8;
    [h addSubview:self.posterView];

    self.titleLabel = [self labelWithFont:[UIFont boldSystemFontOfSize:22] color:[UIColor whiteColor]];
    self.infoLabel = [self labelWithFont:[UIFont systemFontOfSize:14] color:[NVTheme secondaryText]];
    self.descLabel = [self labelWithFont:[UIFont systemFontOfSize:15] color:[UIColor colorWithWhite:0.82 alpha:1]];
    [h addSubview:self.titleLabel];
    [h addSubview:self.infoLabel];
    [h addSubview:self.descLabel];

    self.playButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.playButton.backgroundColor = [NVTheme accent];
    self.playButton.layer.cornerRadius = 8;
    self.playButton.titleLabel.font = [UIFont boldSystemFontOfSize:17];
    [self.playButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [self.playButton addTarget:self action:@selector(playTapped)
              forControlEvents:UIControlEventTouchUpInside];
    self.playButton.hidden = YES;
    [h addSubview:self.playButton];

    self.header = h;
    self.tableView.tableHeaderView = h;
}

- (void)applyMeta {
    NSDictionary *m = [self displayMeta];
    self.titleLabel.text = NVStr(m[@"name"]) ?: NVStr(self.meta[@"name"]) ?: @"";

    NSMutableArray *parts = [NSMutableArray array];
    NSString *s;
    if ((s = NVStr(m[@"releaseInfo"]) ?: NVStr(m[@"year"]))) [parts addObject:s];
    if ((s = NVStr(m[@"runtime"]))) [parts addObject:s];
    if ((s = NVStr(m[@"imdbRating"]))) [parts addObject:[NSString stringWithFormat:@"★ %@", s]];
    NSString *info = [parts componentsJoinedByString:@"  ·  "];
    NSArray *g = m[@"genres"];
    if ([g isKindOfClass:[NSArray class]] && g.count > 0) {
        NSString *gs = [g componentsJoinedByString:@", "];
        info = info.length ? [NSString stringWithFormat:@"%@\n%@", info, gs] : gs;
    }
    self.infoLabel.text = info;
    self.descLabel.text = NVStr(m[@"description"]) ?: @"Sin descripción.";

    NSString *poster = NVStr(m[@"poster"]) ?: NVStr(self.meta[@"poster"]);
    if (poster && ![poster isEqualToString:self.loadedPoster]) {
        self.loadedPoster = poster;
        UIImage *small = [NVImageLoader cachedPoster:poster size:@"small"];
        if (small) self.posterView.image = small;
        [NVImageLoader loadPoster:poster size:@"medium" completion:^(UIImage *img) {
            self.posterView.image = img;
        }];
    }
    [self layoutHeader];
}

- (void)layoutHeader {
    CGFloat w = self.tableView.bounds.size.width;
    if (w <= 0) return;
    CGFloat m = 16, pw = 120, ph = 180;
    self.posterView.frame = CGRectMake(m, m, pw, ph);

    CGFloat x = m + pw + 14, cw = w - x - m, y = m;
    CGSize s1 = [self.titleLabel sizeThatFits:CGSizeMake(cw, CGFLOAT_MAX)];
    self.titleLabel.frame = CGRectMake(x, y, cw, MIN(s1.height, 90));
    y += MIN(s1.height, 90) + 8;
    CGSize s2 = [self.infoLabel sizeThatFits:CGSizeMake(cw, CGFLOAT_MAX)];
    self.infoLabel.frame = CGRectMake(x, y, cw, s2.height);
    y += s2.height;

    CGFloat bottom = MAX(m + ph, y) + 14;
    CGSize s3 = [self.descLabel sizeThatFits:CGSizeMake(w - 2 * m, CGFLOAT_MAX)];
    self.descLabel.frame = CGRectMake(m, bottom, w - 2 * m, s3.height);
    bottom += s3.height + 16;

    if (!self.playButton.hidden) {
        self.playButton.frame = CGRectMake(m, bottom, w - 2 * m, 46);
        bottom += 46 + 16;
    }
    CGSize newSize = CGSizeMake(w, bottom);
    if (!CGSizeEqualToSize(self.header.frame.size, newSize)) {
        self.header.frame = CGRectMake(0, 0, newSize.width, newSize.height);
        self.tableView.tableHeaderView = self.header;
    }
}

#pragma mark - Botón principal

- (NSString *)episodeIDForVideo:(NSDictionary *)v {
    NSString *eid = NVStr(v[@"id"]);
    if (eid.length) return eid;
    return [NSString stringWithFormat:@"%@:%ld:%ld", [self metaID],
            (long)NVInt(v[@"season"]), (long)NVInt(v[@"episode"])];
}

- (NSDictionary *)videoAfterSeason:(NSInteger)s episode:(NSInteger)e {
    for (NSUInteger i = 0; i < self.videos.count; i++) {
        NSDictionary *v = self.videos[i];
        if (NVInt(v[@"season"]) == s && NVInt(v[@"episode"]) == e) {
            return (i + 1 < self.videos.count) ? self.videos[i + 1] : nil;
        }
    }
    return nil;
}

- (void)updatePlayButton {
    NVHistoryStore *hs = [NVHistoryStore shared];
    NSString *mid = [self metaID];
    NSString *name = NVStr(self.meta[@"name"]) ?: @"";
    self.playTarget = nil;
    self.playButton.hidden = YES;

    if (![self isSeries]) {
        double resume = [hs resumePositionForItemID:mid];
        NSString *t = resume > 0
            ? [NSString stringWithFormat:@"▶  Continuar (%@)", [NVHistoryStore clock:resume]]
            : @"▶  Ver ahora";
        [self.playButton setTitle:t forState:UIControlStateNormal];
        self.playButton.hidden = NO;
        self.playTarget = @{ @"itemID": mid, @"title": name };
    } else if (self.videos.count > 0) {
        NSDictionary *e = [hs entryForType:@"series" metaID:mid];
        NSString *lastID = e[@"itemID"];
        NSDictionary *p = lastID ? [hs progressForItemID:lastID] : nil;
        NSInteger s = [e[@"season"] integerValue], ep = [e[@"episode"] integerValue];

        if (p && ![p[@"watched"] boolValue] && [p[@"pos"] doubleValue] > 20) {
            [self.playButton setTitle:[NSString stringWithFormat:@"▶  Continuar T%ld E%ld (%@)",
                                       (long)s, (long)ep, [NVHistoryStore clock:[p[@"pos"] doubleValue]]]
                             forState:UIControlStateNormal];
            self.playButton.hidden = NO;
            self.playTarget = @{ @"itemID": lastID, @"season": @(s), @"episode": @(ep),
                                 @"title": [NSString stringWithFormat:@"%@ %ldx%02ld", name, (long)s, (long)ep] };
        } else if (p && [p[@"watched"] boolValue]) {
            NSDictionary *next = [self videoAfterSeason:s episode:ep];
            if (next && NVInt(next[@"season"]) > 0) {
                NSInteger ns = NVInt(next[@"season"]), ne = NVInt(next[@"episode"]);
                [self.playButton setTitle:[NSString stringWithFormat:@"▶  Siguiente: T%ld E%ld", (long)ns, (long)ne]
                                 forState:UIControlStateNormal];
                self.playButton.hidden = NO;
                self.playTarget = @{ @"itemID": [self episodeIDForVideo:next], @"season": @(ns), @"episode": @(ne),
                                     @"title": [NSString stringWithFormat:@"%@ %ldx%02ld", name, (long)ns, (long)ne] };
            }
        }
    }
    [self layoutHeader];
}

- (void)playTapped {
    NSDictionary *t = self.playTarget;
    if (!t) return;
    [self openStreamsForItemID:t[@"itemID"] title:t[@"title"] season:t[@"season"] episode:t[@"episode"]];
}

- (NSDictionary *)historyMeta {
    NSDictionary *m = [self displayMeta];
    NSMutableDictionary *h = [NSMutableDictionary dictionary];
    h[@"id"] = [self metaID];
    h[@"type"] = [self typeString];
    h[@"name"] = NVStr(m[@"name"]) ?: NVStr(self.meta[@"name"]) ?: @"";
    NSString *poster = NVStr(m[@"poster"]) ?: NVStr(self.meta[@"poster"]);
    if (poster) h[@"poster"] = poster;
    if (NVStr(self.meta[@"_base"])) h[@"_base"] = self.meta[@"_base"];
    return h;
}

- (void)openStreamsForItemID:(NSString *)itemID title:(NSString *)title
                      season:(NSNumber *)season episode:(NSNumber *)episode {
    NVStreamsViewController *vc = [[NVStreamsViewController alloc]
        initWithType:[self typeString] itemID:itemID title:title];
    vc.historyMeta = [self historyMeta];
    vc.season = season;
    vc.episode = episode;
    [self.navigationController pushViewController:vc animated:YES];
}

#pragma mark - Metadatos

- (void)loadFullMeta {
    NSString *mid = [self metaID];
    if (mid.length == 0) { self.metaDone = YES; [self.tableView reloadData]; return; }
    NSMutableArray *bases = [NSMutableArray array];
    NSString *own = NVStr(self.meta[@"_base"]);
    if (own.length > 0) [bases addObject:own];
    if ([mid hasPrefix:@"tt"] && ![bases containsObject:kCinemetaBase]) [bases addObject:kCinemetaBase];
    [self fetchMetaFrom:bases index:0];
}

- (void)fetchMetaFrom:(NSArray *)bases index:(NSUInteger)i {
    if (i >= bases.count) {
        self.metaDone = YES;
        [self.tableView reloadData];
        return;
    }
    NSCharacterSet *allowed = [NSCharacterSet URLPathAllowedCharacterSet];
    NSString *tp = [[self typeString] stringByAddingPercentEncodingWithAllowedCharacters:allowed];
    NSString *ip = [[self metaID] stringByAddingPercentEncodingWithAllowedCharacters:allowed];
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"%@/meta/%@/%@.json", bases[i], tp, ip]];
    if (!url) { [self fetchMetaFrom:bases index:i + 1]; return; }

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.timeoutInterval = 20;
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];

    [[[NSURLSession sharedSession] dataTaskWithRequest:req
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSDictionary *full = nil;
        if (!err && data && [(NSHTTPURLResponse *)resp statusCode] == 200) {
            id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            id m = [json isKindOfClass:[NSDictionary class]] ? json[@"meta"] : nil;
            if ([m isKindOfClass:[NSDictionary class]]) full = m;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!full) { [self fetchMetaFrom:bases index:i + 1]; return; }
            NSArray *vids = [full[@"videos"] isKindOfClass:[NSArray class]] ? full[@"videos"] : @[];
            if ([self isSeries] && vids.count == 0 && i + 1 < bases.count) {
                [self fetchMetaFrom:bases index:i + 1];
                return;
            }
            self.fullMeta = full;
            [self setVideos:vids];
            self.metaDone = YES;
            [self applyMeta];
            [self updatePlayButton];
            [self.tableView reloadData];
        });
    }] resume];
}

- (void)setVideos:(NSArray *)raw {
    NSMutableArray *clean = [NSMutableArray array];
    for (id v in raw) {
        if (![v isKindOfClass:[NSDictionary class]]) continue;
        if (NVInt(v[@"season"]) == NSIntegerMin || NVInt(v[@"episode"]) == NSIntegerMin) continue;
        [clean addObject:v];
    }
    [clean sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSInteger sa = NVSeasonKey(NVInt(a[@"season"])), sb = NVSeasonKey(NVInt(b[@"season"]));
        if (sa != sb) return sa < sb ? NSOrderedAscending : NSOrderedDescending;
        NSInteger ea = NVInt(a[@"episode"]), eb = NVInt(b[@"episode"]);
        return ea < eb ? NSOrderedAscending : (ea > eb ? NSOrderedDescending : NSOrderedSame);
    }];
    _videos = clean;

    NSMutableArray *seasons = [NSMutableArray array];
    for (NSDictionary *v in clean) {
        NSNumber *s = @(NVInt(v[@"season"]));
        if (![seasons containsObject:s]) [seasons addObject:s];
    }
    _seasons = seasons;

    // Temporada inicial: la última vista; si no, la primera (la 1 antes que "especiales")
    NSNumber *pick = nil;
    NSDictionary *e = [[NVHistoryStore shared] entryForType:@"series" metaID:[self metaID]];
    if (e[@"season"] && [seasons containsObject:e[@"season"]]) pick = e[@"season"];
    if (!pick) {
        for (NSNumber *s in seasons) if (s.integerValue > 0) { pick = s; break; }
    }
    self.selectedSeason = pick ?: seasons.firstObject;
    [self rebuildEpisodes];
}

- (void)rebuildEpisodes {
    NSMutableArray *eps = [NSMutableArray array];
    for (NSDictionary *v in self.videos) {
        if (self.selectedSeason && NVInt(v[@"season"]) == self.selectedSeason.integerValue) [eps addObject:v];
    }
    self.episodes = eps;
}

#pragma mark - Tabla de episodios

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv {
    return [self isSeries] ? 1 : 0;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return self.episodes.count > 0 ? self.episodes.count : 1;
}

- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)s {
    return self.seasons.count > 0 ? 56 : 0.01;
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    return self.episodes.count > 0 ? 82 : 60;
}

- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)s {
    if (self.seasons.count == 0) return nil;
    CGFloat w = tv.bounds.size.width;
    UIScrollView *sv = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, w, 56)];
    sv.backgroundColor = [NVTheme background];
    sv.showsHorizontalScrollIndicator = NO;

    CGFloat x = 16;
    NSInteger selIndex = 0;
    for (NSUInteger i = 0; i < self.seasons.count; i++) {
        NSNumber *sn = self.seasons[i];
        BOOL sel = [sn isEqual:self.selectedSeason];
        if (sel) selIndex = (NSInteger)i;

        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(x, 10, 56, 36);
        b.layer.cornerRadius = 18;
        b.tag = (NSInteger)i;
        b.backgroundColor = sel ? [NVTheme accent] : [NVTheme card];
        b.titleLabel.font = [UIFont boldSystemFontOfSize:14];
        [b setTitle:(sn.integerValue == 0 ? @"Esp." : [NSString stringWithFormat:@"T%ld", (long)sn.integerValue])
           forState:UIControlStateNormal];
        [b setTitleColor:(sel ? [UIColor whiteColor] : [NVTheme secondaryText]) forState:UIControlStateNormal];
        [b addTarget:self action:@selector(chipTapped:) forControlEvents:UIControlEventTouchUpInside];
        [sv addSubview:b];
        x += 64;
    }
    sv.contentSize = CGSizeMake(x + 8, 56);
    CGFloat off = 16 + selIndex * 64 - w / 2 + 28;
    CGFloat maxOff = MAX(0, sv.contentSize.width - w);
    sv.contentOffset = CGPointMake(MAX(0, MIN(off, maxOff)), 0);
    return sv;
}

- (void)chipTapped:(UIButton *)b {
    if (b.tag < 0 || b.tag >= (NSInteger)self.seasons.count) return;
    self.selectedSeason = self.seasons[b.tag];
    [self rebuildEpisodes];
    [self.tableView reloadData];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (self.episodes.count == 0) {
        static NSString *sid = @"statusRow";
        UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:sid];
        if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:sid];
        c.backgroundColor = [NVTheme background];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = self.metaDone ? @"Sin episodios disponibles" : @"Cargando episodios…";
        c.textLabel.textColor = [NVTheme secondaryText];
        c.textLabel.textAlignment = NSTextAlignmentCenter;
        return c;
    }

    static NSString *cid = @"epRow";
    NVMediaRowCell *cell = [tv dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[NVMediaRowCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid];
        cell.thumbWidth = 112;
    }
    NSDictionary *v = self.episodes[ip.row];
    NSInteger ep = NVInt(v[@"episode"]);
    NSString *name = NVStr(v[@"title"]) ?: NVStr(v[@"name"]) ?: [NSString stringWithFormat:@"Episodio %ld", (long)ep];
    cell.titleLabel.text = [NSString stringWithFormat:@"%ld. %@", (long)ep, name];

    NSString *rel = NVStr(v[@"released"]);
    NSString *date = rel.length >= 10 ? [rel substringToIndex:10] : nil;
    BOOL upcoming = date && [date compare:self.todayString] == NSOrderedDescending;

    NSDictionary *p = [[NVHistoryStore shared] progressForItemID:[self episodeIDForVideo:v]];
    if (p && [p[@"watched"] boolValue]) {
        cell.subLabel.text = @"✓ Visto";
        cell.subLabel.textColor = [UIColor colorWithRed:0.35 green:0.78 blue:0.45 alpha:1];
    } else if (p && [p[@"pos"] doubleValue] > 20) {
        cell.subLabel.text = [NSString stringWithFormat:@"Reanudar en %@ / %@",
                              [NVHistoryStore clock:[p[@"pos"] doubleValue]],
                              [NVHistoryStore clock:[p[@"dur"] doubleValue]]];
        double dur = [p[@"dur"] doubleValue];
        cell.progress = dur > 0 ? [p[@"pos"] doubleValue] / dur : 0;
    } else if (date) {
        cell.subLabel.text = upcoming ? [date stringByAppendingString:@" · próximamente"] : date;
    }

    NSString *thumb = NVStr(v[@"thumbnail"]);
    cell.imageKey = thumb;
    UIImage *cached = [NVImageLoader cachedURL:thumb];
    if (cached) {
        cell.thumb.image = cached;
    } else if (thumb) {
        [NVImageLoader loadURL:thumb completion:^(UIImage *img) {
            if ([thumb isEqual:cell.imageKey]) cell.thumb.image = img;
        }];
    }
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (self.episodes.count == 0) return;
    NSDictionary *v = self.episodes[ip.row];
    NSInteger s = NVInt(v[@"season"]), e = NVInt(v[@"episode"]);
    NSString *name = NVStr(self.meta[@"name"]) ?: @"";
    [self openStreamsForItemID:[self episodeIDForVideo:v]
                         title:[NSString stringWithFormat:@"%@ %ldx%02ld", name, (long)s, (long)e]
                        season:@(s) episode:@(e)];
}

#pragma mark - Biblioteca


- (void)libraryTapped {
    NVLibraryStore *lib = [NVLibraryStore shared];
    if ([lib containsID:[self metaID]]) {
        [lib removeID:[self metaID]];
    } else {
        [lib addFromMeta:[self displayMeta]];
    }
    [self updateLibraryButton];
    [[NVSyncEngine shared] libraryChangedLocally];
}

#pragma mark - Vistos desde la lista de episodios

- (void)setWatchedAtRow:(NSInteger)row watched:(BOOL)watched {
    if (row < 0 || row >= (NSInteger)self.episodes.count) return;
    NSDictionary *v = self.episodes[row];

    [[NVSyncEngine shared] setWatched:watched
                               metaID:[self metaID]
                                 type:@"series"
                                title:NVStr(self.meta[@"name"]) ?: @""
                               season:@(NVInt(v[@"season"]))
                              episode:@(NVInt(v[@"episode"]))
                               itemID:[self episodeIDForVideo:v]];

    [self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:row inSection:0]]
                          withRowAnimation:UITableViewRowAnimationNone];
}

// Deslizar a la izquierda: iOS 8 y superiores
- (NSArray *)tableView:(UITableView *)tv editActionsForRowAtIndexPath:(NSIndexPath *)ip {
    NSLog(@"[NVUI] editActions fila=%ld", (long)ip.row);
    if (self.episodes.count == 0) return nil;
    NSInteger row = ip.row;

    UITableViewRowAction *unwatched =
        [UITableViewRowAction rowActionWithStyle:UITableViewRowActionStyleDestructive
                                           title:@"No visto"
                                         handler:^(UITableViewRowAction *a, NSIndexPath *p) {
        [self setWatchedAtRow:row watched:NO];
    }];

    UITableViewRowAction *watched =
        [UITableViewRowAction rowActionWithStyle:UITableViewRowActionStyleNormal
                                           title:@"Visto"
                                         handler:^(UITableViewRowAction *a, NSIndexPath *p) {
        [self setWatchedAtRow:row watched:YES];
    }];
    watched.backgroundColor = [UIColor colorWithRed:0.35 green:0.78 blue:0.45 alpha:1];

    return @[unwatched, watched];
}

// Deslizar a la derecha: solo iOS 11 o superior (el iPhone 6 con iOS 12 sí lo tendrá)
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 110000
- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv
    leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (self.episodes.count == 0) return nil;
    NSInteger row = ip.row;

    UIContextualAction *watched =
        [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
                                                title:@"Visto"
                                              handler:^(UIContextualAction *a, UIView *source,
                                                        void (^completion)(BOOL)) {
        [self setWatchedAtRow:row watched:YES];
        completion(YES);
    }];
    watched.backgroundColor = [UIColor colorWithRed:0.35 green:0.78 blue:0.45 alpha:1];
    return [UISwipeActionsConfiguration configurationWithActions:@[watched]];
}
#endif

- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip {
    return self.episodes.count > 0;
}

#pragma mark - Mantener presionado un episodio

- (void)episodeLongPressed:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    if (self.episodes.count == 0) return;

    NSIndexPath *ip = [self.tableView indexPathForRowAtPoint:[g locationInView:self.tableView]];
    if (!ip) return;

    NSInteger row = ip.row;
    NSDictionary *v = self.episodes[row];
    NSString *label = [NSString stringWithFormat:@"%ldx%02ld",
                       (long)NVInt(v[@"season"]), (long)NVInt(v[@"episode"])];

    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:label
                                            message:nil
                                     preferredStyle:UIAlertControllerStyleAlert];

    [alert addAction:[UIAlertAction actionWithTitle:@"Marcar como visto"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
        [self setWatchedAtRow:row watched:YES];
    }]];

    [alert addAction:[UIAlertAction actionWithTitle:@"Marcar como no visto"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
        [self setWatchedAtRow:row watched:NO];
    }]];

    [alert addAction:[UIAlertAction actionWithTitle:@"Cancelar"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];

    [self presentViewController:alert animated:YES completion:nil];
}

- (void)updateLibraryButton {
    BOOL has = [[NVLibraryStore shared] containsID:[self metaID]];
    self.libraryItem.title = has ? @"✓ En biblioteca" : @"+ Biblioteca";
}

- (BOOL)movieWatched {
    NSDictionary *p = [[NVHistoryStore shared] progressForItemID:[self metaID]];
    return [p[@"watched"] boolValue];
}

- (void)updateWatchedButton {
    self.watchedItem.title = [self movieWatched] ? @"✓ Visto" : @"Marcar visto";
}

- (void)watchedTapped {
    BOOL newValue = ![self movieWatched];
    [[NVSyncEngine shared] setWatched:newValue
                               metaID:[self metaID]
                                 type:@"movie"
                                title:NVStr(self.meta[@"name"]) ?: @""
                               season:nil
                              episode:nil
                               itemID:[self metaID]];
    [self updateWatchedButton];
}
@end
