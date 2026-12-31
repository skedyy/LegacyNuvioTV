#import "NVLocalization.h"
#import "NVHomeViewController.h"
#import "NVAddonStore.h"
#import "NVHistoryStore.h"
#import "NVDetailViewController.h"
#import "NVImageLoader.h"
#import "NVTheme.h"
#import <QuartzCore/QuartzCore.h>

#pragma mark - Celda de carátula

@interface NVPosterCell : UICollectionViewCell
@property (nonatomic, strong) UIImageView *posterView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, copy) NSString *posterKey;
@end

@implementation NVPosterCell

- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        _posterView = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, f.size.width, 168)];
        _posterView.backgroundColor = [NVTheme card];
        _posterView.contentMode = UIViewContentModeScaleAspectFill;
        _posterView.clipsToBounds = YES;
        _posterView.layer.cornerRadius = 6;
        [self.contentView addSubview:_posterView];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 172, f.size.width, 32)];
        _titleLabel.numberOfLines = 2;
        _titleLabel.font = [UIFont systemFontOfSize:12];
        _titleLabel.textColor = [UIColor colorWithWhite:0.85 alpha:1];
        [self.contentView addSubview:_titleLabel];
    }
    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.posterView.image = nil;
    self.posterKey = nil;
    self.titleLabel.text = nil;
}

@end

#pragma mark - Fila horizontal

@interface NVRailCell : UITableViewCell <UICollectionViewDataSource, UICollectionViewDelegate>
@property (nonatomic, strong) UICollectionView *collection;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) NSArray *items;
@property (nonatomic, copy) void (^onSelect)(NSDictionary *meta);
- (void)configureWithItems:(NSArray *)items status:(NSString *)status;
@end

@implementation NVRailCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid {
    if ((self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:rid])) {
        self.backgroundColor = [NVTheme background];
        self.selectionStyle = UITableViewCellSelectionStyleNone;

        UICollectionViewFlowLayout *layout = [[UICollectionViewFlowLayout alloc] init];
        layout.scrollDirection = UICollectionViewScrollDirectionHorizontal;
        layout.itemSize = CGSizeMake(112, 206);
        layout.minimumLineSpacing = 12;
        layout.sectionInset = UIEdgeInsetsMake(4, 16, 4, 16);

        _collection = [[UICollectionView alloc] initWithFrame:self.contentView.bounds
                                         collectionViewLayout:layout];
        _collection.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _collection.backgroundColor = [UIColor clearColor];
        _collection.showsHorizontalScrollIndicator = NO;
        _collection.dataSource = self;
        _collection.delegate = self;
        [_collection registerClass:[NVPosterCell class] forCellWithReuseIdentifier:@"poster"];
        [self.contentView addSubview:_collection];

        _statusLabel = [[UILabel alloc] init];
        _statusLabel.textColor = [NVTheme secondaryText];
        _statusLabel.font = [UIFont systemFontOfSize:14];
        _statusLabel.textAlignment = NSTextAlignmentCenter;
        _statusLabel.numberOfLines = 0;
        _statusLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [self.contentView addSubview:_statusLabel];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width, h = self.contentView.bounds.size.height;
    self.statusLabel.frame = CGRectMake(16, 0, w - 32, h);
}

- (void)configureWithItems:(NSArray *)items status:(NSString *)status {
    if (items != self.items) {
        self.items = items;
        [self.collection reloadData];
        self.collection.contentOffset = CGPointZero;
    }
    self.statusLabel.text = items.count > 0 ? nil : status;
    self.statusLabel.hidden = items.count > 0;
}

- (NSInteger)collectionView:(UICollectionView *)cv numberOfItemsInSection:(NSInteger)s {
    return self.items.count;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)cv cellForItemAtIndexPath:(NSIndexPath *)ip {
    NVPosterCell *c = [cv dequeueReusableCellWithReuseIdentifier:@"poster" forIndexPath:ip];
    NSDictionary *m = self.items[ip.item];
    c.titleLabel.text = [m[@"name"] isKindOfClass:[NSString class]] ? m[@"name"] : @"";

    NSString *poster = [m[@"poster"] isKindOfClass:[NSString class]] ? m[@"poster"] : nil;
    c.posterKey = poster;
    UIImage *cached = [NVImageLoader cachedPoster:poster size:@"small"];
    if (cached) {
        c.posterView.image = cached;
    } else if (poster) {
        [NVImageLoader loadPoster:poster size:@"small" completion:^(UIImage *img) {
            if ([poster isEqual:c.posterKey]) c.posterView.image = img;
        }];
    }
    return c;
}

- (void)collectionView:(UICollectionView *)cv didSelectItemAtIndexPath:(NSIndexPath *)ip {
    if (self.onSelect) self.onSelect(self.items[ip.item]);
}

@end

#pragma mark - Pantalla

@interface NVHomeViewController ()
@property (nonatomic, strong) NSArray *catalogs;
@property (nonatomic, strong) NSMutableDictionary *data;     // @(índice) -> NSArray de metas, o NSString de estado
@property (nonatomic, strong) NSArray *continueItems;
@property (nonatomic, copy) NSString *status;
@property (nonatomic, assign) NSInteger generation;
@property (nonatomic, assign) NSUInteger seenAddonRevision;
@property (nonatomic, assign) NSUInteger seenHistoryRevision;
@property (nonatomic, assign) BOOL loadedOnce;
@end

@implementation NVHomeViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = NVL(@"home.title");
    self.catalogs = @[];
    self.continueItems = @[];
    self.data = [NSMutableDictionary dictionary];
    self.status = NVL(@"home.reading_addons");

    [NVTheme styleTableView:self.tableView];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;

    UIRefreshControl *rc = [[UIRefreshControl alloc] init];
    rc.tintColor = [UIColor whiteColor];
    [rc addTarget:self action:@selector(refreshAll) forControlEvents:UIControlEventValueChanged];
    self.refreshControl = rc;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (!self.loadedOnce || [NVAddonStore shared].revision != self.seenAddonRevision) {
        self.loadedOnce = YES;
        [self refreshAll];
    } else if ([NVHistoryStore shared].revision != self.seenHistoryRevision) {
        [self rebuildContinue];
        [self.tableView reloadData];
    }
}

#pragma mark - Datos

- (void)rebuildContinue {
    self.seenHistoryRevision = [NVHistoryStore shared].revision;
    NSMutableArray *items = [NSMutableArray array];
    for (NSDictionary *e in [[NVHistoryStore shared] unfinishedEntries]) {
        NSMutableDictionary *m = [NSMutableDictionary dictionary];
        m[@"id"] = e[@"id"];
        m[@"type"] = e[@"type"];
        m[@"name"] = e[@"name"] ?: @"";
        if (e[@"poster"]) m[@"poster"] = e[@"poster"];
        if (e[@"_base"]) m[@"_base"] = e[@"_base"];
        [items addObject:m];
        if (items.count >= 15) break;
    }
    self.continueItems = items;
}

- (void)refreshAll {
    self.seenAddonRevision = [NVAddonStore shared].revision;
    NSInteger gen = ++self.generation;
    self.data = [NSMutableDictionary dictionary];
    self.catalogs = @[];
    self.status = NVL(@"home.reading_addons");
    [self rebuildContinue];
    [self.tableView reloadData];

    [[NVAddonStore shared] loadManifests:^{
        if (gen != self.generation) return;
        NSArray *all = [[NVAddonStore shared] catalogEntries];
        self.catalogs = all.count > 40 ? [all subarrayWithRange:NSMakeRange(0, 40)] : all;
        if (self.catalogs.count == 0) {
            self.status = [NVAddonStore shared].addons.count == 0
                ? NVL(@"home.no_addons")
                : NVL(@"home.no_catalogs");
        }
        [self.refreshControl endRefreshing];
        [self.tableView reloadData];
    }];
}

- (void)fetchCatalogAtIndex:(NSInteger)idx {
    if (idx < 0 || idx >= (NSInteger)self.catalogs.count) return;
    if (self.data[@(idx)]) return;
    self.data[@(idx)] = NVL(@"home.loading");

    NSDictionary *cat = self.catalogs[idx];
    NSInteger gen = self.generation;
    NSCharacterSet *allowed = [NSCharacterSet URLPathAllowedCharacterSet];
    NSString *tp = [cat[@"type"] stringByAddingPercentEncodingWithAllowedCharacters:allowed];
    NSString *cp = [cat[@"id"] stringByAddingPercentEncodingWithAllowedCharacters:allowed];
    NSURL *url = [NSURL URLWithString:
        [NSString stringWithFormat:@"%@/catalog/%@/%@.json", cat[@"base"], tp, cp]];
    if (!url) { self.data[@(idx)] = NVL(@"home.url_invalid"); return; }

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.timeoutInterval = 30;
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];

    [[[NSURLSession sharedSession] dataTaskWithRequest:req
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *error) {
        id result = nil;
        if (error) {
            result = [NSString stringWithFormat:@"Error de red (%ld)", (long)error.code];
        } else if ([(NSHTTPURLResponse *)resp statusCode] != 200) {
            result = [NSString stringWithFormat:@"HTTP %ld", (long)[(NSHTTPURLResponse *)resp statusCode]];
        } else {
            id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            id metas = [json isKindOfClass:[NSDictionary class]] ? json[@"metas"] : nil;
            NSMutableArray *list = [NSMutableArray array];
            if ([metas isKindOfClass:[NSArray class]]) {
                for (id item in metas) {
                    if (![item isKindOfClass:[NSDictionary class]]) continue;
                    if (![item[@"id"] isKindOfClass:[NSString class]]) continue;
                    if (![item[@"name"] isKindOfClass:[NSString class]]) continue;
                    NSMutableDictionary *m = [item mutableCopy];
                    if (![m[@"type"] isKindOfClass:[NSString class]]) m[@"type"] = cat[@"type"];
                    m[@"_base"] = cat[@"base"];
                    [list addObject:m];
                    if (list.count >= 40) break;
                }
            }
            result = list.count > 0 ? (id)list : (id)NVL(@"home.no_content");
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (gen != self.generation) return;
            self.data[@(idx)] = result;
            NSInteger sec = idx + (self.continueItems.count > 0 ? 1 : 0);
            if (sec < [self.tableView numberOfSections]) {
                [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:sec]
                              withRowAnimation:UITableViewRowAnimationNone];
            }
        });
    }] resume];
}

#pragma mark - Tabla

- (BOOL)showsEmpty { return self.catalogs.count == 0 && self.continueItems.count == 0; }
- (BOOL)isContinueSection:(NSInteger)s { return self.continueItems.count > 0 && s == 0; }
- (NSInteger)catalogIndexForSection:(NSInteger)s { return s - (self.continueItems.count > 0 ? 1 : 0); }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv {
    if ([self showsEmpty]) return 1;
    return (self.continueItems.count > 0 ? 1 : 0) + (NSInteger)self.catalogs.count;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return 1; }

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    return [self showsEmpty] ? 90 : 216;
}

- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)s {
    return [self showsEmpty] ? 0.01 : 38;
}

- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)s {
    if ([self showsEmpty]) return nil;
    NSString *title, *right = nil;
    if ([self isContinueSection:s]) {
        title = NVL(@"home.continue");
    } else {
        NSDictionary *cat = self.catalogs[[self catalogIndexForSection:s]];
        NSString *tl = [cat[@"type"] isEqual:@"movie"] ? NVL(@"home.movies")
                     : ([cat[@"type"] isEqual:@"series"] ? NVL(@"home.series") : cat[@"type"]);
        title = [NSString stringWithFormat:@"%@ · %@", cat[@"name"], tl];
        right = cat[@"addon"];
    }
    CGFloat w = tv.bounds.size.width;
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 38)];
    v.backgroundColor = [NVTheme background];

    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(16, 10, w - 16 - 220, 24)];
    l.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    l.font = [UIFont boldSystemFontOfSize:17];
    l.textColor = [UIColor whiteColor];
    l.text = title;
    [v addSubview:l];

    if (right) {
        UILabel *r = [[UILabel alloc] initWithFrame:CGRectMake(w - 16 - 200, 14, 200, 18)];
        r.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        r.font = [UIFont systemFontOfSize:11];
        r.textColor = [NVTheme secondaryText];
        r.textAlignment = NSTextAlignmentRight;
        r.text = right;
        [v addSubview:r];
    }
    return v;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if ([self showsEmpty]) {
        static NSString *eid = @"emptyCell";
        UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:eid];
        if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:eid];
        c.backgroundColor = [NVTheme background];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = self.status;
        c.textLabel.numberOfLines = 0;
        c.textLabel.textAlignment = NSTextAlignmentCenter;
        c.textLabel.textColor = [NVTheme secondaryText];
        return c;
    }

    static NSString *rid = @"rail";
    NVRailCell *cell = [tv dequeueReusableCellWithIdentifier:rid];
    if (!cell) cell = [[NVRailCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:rid];

    __weak NVHomeViewController *weakSelf = self;
    cell.onSelect = ^(NSDictionary *meta) { [weakSelf openMeta:meta]; };

    if ([self isContinueSection:ip.section]) {
        [cell configureWithItems:self.continueItems status:nil];
    } else {
        NSInteger idx = [self catalogIndexForSection:ip.section];
        id d = self.data[@(idx)];
        if (!d) {
            [self fetchCatalogAtIndex:idx];
            d = self.data[@(idx)];
        }
        if ([d isKindOfClass:[NSArray class]]) [cell configureWithItems:d status:nil];
        else [cell configureWithItems:nil status:d];
    }
    return cell;
}

- (void)openMeta:(NSDictionary *)meta {
    NVDetailViewController *vc = [[NVDetailViewController alloc] initWithMeta:[meta mutableCopy]];
    [self.navigationController pushViewController:vc animated:YES];
}

@end
