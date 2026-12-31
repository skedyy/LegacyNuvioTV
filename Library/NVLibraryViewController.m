#import "NVLocalization.h"
#import "NVLibraryViewController.h"
#import "NVLibraryStore.h"
#import "NVMediaRowCell.h"
#import "NVImageLoader.h"
#import "NVDetailViewController.h"
#import "NVHistoryViewController.h"
#import "NVTheme.h"
#import "NVThemedTableViewController.h"
#import "NVDownloadsViewController.h"
#import "NVKodiLauncher.h"

static UITableViewCell *NVMessageCell(UITableView *tv, NSString *text) {
    static NSString *mid = @"msgRow";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:mid];
    if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:mid];
    c.textLabel.text = text;
    c.textLabel.numberOfLines = 0;
    c.textLabel.textColor = [NVTheme secondaryText];
    c.backgroundColor = [NVTheme card];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    return c;
}

#pragma mark - Carpetas de una colección

@interface NVCollectionFoldersViewController : NVThemedTableViewController
@property (nonatomic, copy) NSArray *folders;
@end

@implementation NVCollectionFoldersViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor = [NVTheme background];
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return MAX(self.folders.count, 1);
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (self.folders.count == 0) return NVMessageCell(tv, NVL(@"library.collection_empty"));
    static NSString *cid = @"folderRow";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:cid];
    if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid];
    c.backgroundColor = [NVTheme card];
    c.textLabel.text = self.folders[ip.row];
    c.textLabel.textColor = [UIColor whiteColor];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    return c;
}

@end

#pragma mark - Biblioteca (títulos guardados)

@interface NVLibraryItemsViewController : NVThemedTableViewController
@property (nonatomic, strong) UISegmentedControl *typeControl;
@property (nonatomic, strong) NSArray *items;
@property (nonatomic, strong) NSDateFormatter *dateFormatter;
@end

@implementation NVLibraryItemsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor = [NVTheme background];

    CGFloat w = self.view.bounds.size.width;
    self.typeControl = [[UISegmentedControl alloc] initWithItems:@[NVL(@"library.filter_all"), @"Películas", @"Series"]];
    self.typeControl.frame = CGRectMake(12, 8, w - 24, 30);
    self.typeControl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.typeControl.selectedSegmentIndex = 0;
    [self.typeControl addTarget:self action:@selector(reload)
               forControlEvents:UIControlEventValueChanged];

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 46)];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [header addSubview:self.typeControl];
    self.tableView.tableHeaderView = header;

    self.dateFormatter = [[NSDateFormatter alloc] init];
    self.dateFormatter.dateStyle = NSDateFormatterMediumStyle;
    self.dateFormatter.timeStyle = NSDateFormatterNoStyle;

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reload)
                                                 name:NVLibraryChangedNotification object:nil];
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
    self.items = [self visibleItems];
    [self.tableView reloadData];
}

- (NSArray *)visibleItems {
    NSArray *all = [[NVLibraryStore shared] items];
    NSInteger filter = self.typeControl.selectedSegmentIndex;
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *it in all) {
        NSString *type = it[@"type"];
        if (filter == 1 && ![type isEqualToString:@"movie"]) continue;
        if (filter == 2 && ![type isEqualToString:@"series"]) continue;
        [out addObject:it];
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [b[@"added_at"] compare:a[@"added_at"]];
    }];
    return out;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return MAX(self.items.count, 1);
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (self.items.count == 0) {
        return NVMessageCell(tv, NVL(@"library.empty"));
    }

    static NSString *cid = @"libRow";
    NVMediaRowCell *cell = [tv dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[NVMediaRowCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid];
        cell.thumbWidth = 56;
    }

    NSDictionary *it = self.items[ip.row];
    cell.titleLabel.text = it[@"name"];
    NSString *typeText = [it[@"type"] isEqual:@"movie"] ? @"Película" : @"Serie";
    NSDate *added = [NSDate dateWithTimeIntervalSince1970:[it[@"added_at"] doubleValue]];
    cell.subLabel.text = [NSString stringWithFormat:@"%@ · %@",
                          typeText, [self.dateFormatter stringFromDate:added]];

    NSString *poster = it[@"poster"];
    cell.imageKey = poster;
    cell.thumb.image = nil;
    if (poster.length) {
        UIImage *cached = [NVImageLoader cachedPoster:poster size:@"small"];
        if (cached) {
            cell.thumb.image = cached;
        } else {
            [NVImageLoader loadPoster:poster size:@"small" completion:^(UIImage *img) {
                if ([poster isEqual:cell.imageKey]) cell.thumb.image = img;
            }];
        }
    }
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (self.items.count == 0) return;

    NSDictionary *it = self.items[ip.row];
    NSMutableDictionary *meta = [NSMutableDictionary dictionaryWithDictionary:@{
        @"id": it[@"id"],
        @"type": it[@"type"],
        @"name": it[@"name"] ?: it[@"id"]
    }];
    if (it[@"poster"]) meta[@"poster"] = it[@"poster"];

    NVDetailViewController *vc = [[NVDetailViewController alloc] initWithMeta:meta];
    [self.navigationController pushViewController:vc animated:YES];
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    return self.items.count > 0 ? 96 : 60;
}

@end

#pragma mark - Colecciones

@interface NVCollectionsViewController : NVThemedTableViewController
@property (nonatomic, strong) NSArray *collections;
@end

@implementation NVCollectionsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor = [NVTheme background];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reload)
                                                 name:NVLibraryChangedNotification object:nil];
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
    self.collections = [self parsedCollections];
    [self.tableView reloadData];
}

- (NSArray *)parsedCollections {
    NSString *raw = [NVLibraryStore shared].collectionsRawJSON;
    NSData *data = raw ? [raw dataUsingEncoding:NSUTF8StringEncoding] : nil;
    id root = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;

    NSArray *rows = nil;
    if ([root isKindOfClass:[NSArray class]]) {
        rows = root;
    } else if ([root isKindOfClass:[NSDictionary class]]) {
        rows = root[@"collections"];
    }

    NSMutableArray *out = [NSMutableArray array];
    for (id c in rows) {
        if (![c isKindOfClass:[NSDictionary class]]) continue;
        NSString *name = c[@"name"] ?: c[@"title"] ?: NVL(@"library.no_name");

        NSMutableArray *folderNames = [NSMutableArray array];
        id folders = c[@"folders"];
        if ([folders isKindOfClass:[NSArray class]]) {
            for (id f in folders) {
                if (![f isKindOfClass:[NSDictionary class]]) continue;
                [folderNames addObject:f[@"title"] ?: f[@"name"] ?: NVL(@"library.folder")];
            }
        }
        [out addObject:@{@"name": name, @"folders": folderNames}];
    }

    NSLog(@"[NVLib] colecciones=%lu raw=%.200s", (unsigned long)out.count, raw.UTF8String ?: "");
    return out;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return MAX(self.collections.count, 1);
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (self.collections.count == 0) {
        return NVMessageCell(tv, NVL(@"library.no_collections"));
    }

    static NSString *cid = @"collRow";
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:cid];
    }
    NSDictionary *c = self.collections[ip.row];
    NSArray *folders = c[@"folders"];
    cell.backgroundColor = [NVTheme card];
    cell.textLabel.text = c[@"name"];
    cell.textLabel.textColor = [UIColor whiteColor];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu carpetas", (unsigned long)folders.count];
    cell.detailTextLabel.textColor = [NVTheme secondaryText];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (self.collections.count == 0) return;

    NSDictionary *c = self.collections[ip.row];
    NVCollectionFoldersViewController *vc = [[NVCollectionFoldersViewController alloc]
                                             initWithStyle:UITableViewStyleGrouped];
    vc.title = c[@"name"];
    vc.folders = c[@"folders"];
    [self.navigationController pushViewController:vc animated:YES];
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    return 60;
}

@end

#pragma mark - Contenedor: Historial | Biblioteca | Colecciones

@interface NVLibraryViewController ()
@property (nonatomic, strong) UISegmentedControl *segmented;
@property (nonatomic, strong) UIViewController *current;
@property (nonatomic, strong) UIViewController *historyVC;
@property (nonatomic, strong) UIViewController *itemsVC;
@property (nonatomic, strong) UIViewController *collectionsVC;
@property (nonatomic, strong) UIViewController *downloadsVC;
@end

@implementation NVLibraryViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = NVL(@"library.title");
    self.view.backgroundColor = [NVTheme background];
    // Las vistas hijas empiezan debajo de la barra de navegación
    self.edgesForExtendedLayout = UIRectEdgeNone;

    self.segmented = [[UISegmentedControl alloc] initWithItems:@[@"Historial", NVL(@"library.segment_library"), NVL(@"library.segment_collections"), NVL(@"library.segment_downloads")]];
    self.segmented.frame = CGRectMake(0, 0, 340, 30);
    self.segmented.selectedSegmentIndex = 0;
    [self.segmented addTarget:self action:@selector(segmentChanged)
             forControlEvents:UIControlEventValueChanged];
    self.navigationItem.titleView = self.segmented;

    self.historyVC = [[NVHistoryViewController alloc] initWithStyle:UITableViewStylePlain];
    self.itemsVC = [[NVLibraryItemsViewController alloc] initWithStyle:UITableViewStylePlain];
    self.collectionsVC = [[NVCollectionsViewController alloc] initWithStyle:UITableViewStylePlain];
    self.downloadsVC = [[NVDownloadsViewController alloc] initWithStyle:UITableViewStylePlain];

    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Kodi" style:UIBarButtonItemStylePlain
                                        target:self action:@selector(testKodiTapped)];

    [self showChild:self.historyVC];
}

- (void)testKodiTapped {
    NSString *path = @"/var/mobile/Library/Application Support/NVDownloads/tt15975122_2_1.ts";
    [NVKodiLauncher playLocalFile:path completion:^(NSError *err) {
        if (!err) return;
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Kodi"
                                                                   message:err.localizedDescription
                                                            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
    }];
}

- (void)segmentChanged {
    switch (self.segmented.selectedSegmentIndex) {
        case 0:  [self showChild:self.historyVC]; break;
        case 1:  [self showChild:self.itemsVC]; break;
        case 2:  [self showChild:self.collectionsVC]; break;
        default: [self showChild:self.downloadsVC]; break;
    }
}

- (void)showChild:(UIViewController *)child {
    if (self.current == child) return;

    [self.current willMoveToParentViewController:nil];
    [self.current.view removeFromSuperview];
    [self.current removeFromParentViewController];

    [self addChildViewController:child];
    child.view.frame = self.view.bounds;
    child.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:child.view];
    [child didMoveToParentViewController:self];
    self.current = child;
}


@end

#pragma mark - Icono de la pestaña

UIImage *NVLibraryTabIcon(void) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(26, 26), NO, 0);
    [[UIColor blackColor] setFill];
    for (int i = 0; i < 3; i++) {
        CGRect r = CGRectMake(4, 4 + i * 7, 18, 4);
        [[UIBezierPath bezierPathWithRoundedRect:r cornerRadius:2] fill];
    }
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}
