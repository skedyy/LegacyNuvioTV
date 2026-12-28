#import "NVSearchViewController.h"
#import "NVAddonStore.h"
#import "NVDetailViewController.h"
#import "NVImageLoader.h"

@interface NVSearchViewController ()
@property (nonatomic, strong) UISearchBar *searchBar;
@property (nonatomic, strong) NSArray *results;
@property (nonatomic, strong) NSMutableArray *buckets;
@property (nonatomic, copy) NSString *status;
@property (nonatomic, copy) NSString *query;
@property (nonatomic, assign) NSInteger pending;
@property (nonatomic, assign) NSInteger generation;
@property (nonatomic, assign) BOOL focused;
@end

@implementation NVSearchViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Buscar";
    self.results = @[];
    self.buckets = [NSMutableArray array];
    self.status = @"Escribe un título y pulsa Buscar.";

    self.searchBar.barStyle = UIBarStyleBlack;
    self.searchBar.keyboardAppearance = UIKeyboardAppearanceDark;
    self.searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
    self.searchBar.delegate = self;
    self.searchBar.placeholder = @"Películas y series";
    self.searchBar.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.tableView.tableHeaderView = self.searchBar;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.focused) {
        self.focused = YES;
        [self.searchBar becomeFirstResponder];
    }
}

#pragma mark - Búsqueda

- (void)searchBarSearchButtonClicked:(UISearchBar *)bar {
    NSString *q = [bar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    [bar resignFirstResponder];
    if (q.length == 0) return;
    [self startSearch:q];
}

- (void)startSearch:(NSString *)q {
    self.query = q;
    NSInteger gen = ++self.generation;
    self.results = @[];
    self.buckets = [NSMutableArray array];
    self.pending = 0;
    self.status = @"Buscando…";
    [self.tableView reloadData];

    NVAddonStore *store = [NVAddonStore shared];
    NSArray *cats = [store searchCatalogEntries];
    if (cats.count == 0) {
        // Puede que los manifests aún no estén cargados
        [store loadManifests:^{
            if (gen != self.generation) return;
            [self runSearch:q catalogs:[store searchCatalogEntries] generation:gen];
        }];
    } else {
        [self runSearch:q catalogs:cats generation:gen];
    }
}

- (void)runSearch:(NSString *)q catalogs:(NSArray *)all generation:(NSInteger)gen {
    if (all.count == 0) {
        self.status = @"Ningún addon admite búsqueda. Añade uno con catálogos de búsqueda (por ejemplo Cinemeta).";
        [self.tableView reloadData];
        return;
    }
    NSArray *cats = all.count > 20 ? [all subarrayWithRange:NSMakeRange(0, 20)] : all;
    self.pending = cats.count;
    for (NSUInteger k = 0; k < cats.count; k++) [self.buckets addObject:@[]];

    NSCharacterSet *safe = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"];
    NSString *enc = [q stringByAddingPercentEncodingWithAllowedCharacters:safe];
    NSCharacterSet *pathOK = [NSCharacterSet URLPathAllowedCharacterSet];

    for (NSUInteger k = 0; k < cats.count; k++) {
        NSDictionary *c = cats[k];
        NSString *tp = [c[@"type"] stringByAddingPercentEncodingWithAllowedCharacters:pathOK];
        NSString *cp = [c[@"id"] stringByAddingPercentEncodingWithAllowedCharacters:pathOK];
        NSURL *url = [NSURL URLWithString:
            [NSString stringWithFormat:@"%@/catalog/%@/%@/search=%@.json", c[@"base"], tp, cp, enc]];
        if (!url) { [self bucketDone:k list:@[] generation:gen]; continue; }

        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
        req.timeoutInterval = 20;
        [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];

        [[[NSURLSession sharedSession] dataTaskWithRequest:req
            completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            NSMutableArray *list = [NSMutableArray array];
            if (!err && data && [(NSHTTPURLResponse *)resp statusCode] == 200) {
                id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                id metas = [json isKindOfClass:[NSDictionary class]] ? json[@"metas"] : nil;
                if ([metas isKindOfClass:[NSArray class]]) {
                    for (id item in metas) {
                        if (![item isKindOfClass:[NSDictionary class]]) continue;
                        if (![item[@"id"] isKindOfClass:[NSString class]]) continue;
                        if (![item[@"name"] isKindOfClass:[NSString class]]) continue;
                        NSMutableDictionary *m = [item mutableCopy];
                        if (![m[@"type"] isKindOfClass:[NSString class]]) m[@"type"] = c[@"type"];
                        m[@"_base"] = c[@"base"];
                        m[@"_addon"] = c[@"addon"];
                        [list addObject:m];
                    }
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                [self bucketDone:k list:list generation:gen];
            });
        }] resume];
    }
}

- (void)bucketDone:(NSUInteger)k list:(NSArray *)list generation:(NSInteger)gen {
    if (gen != self.generation) return;
    if (k < self.buckets.count) self.buckets[k] = list;
    self.pending--;

    NSMutableArray *flat = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (NSArray *b in self.buckets) {
        for (NSDictionary *m in b) {
            NSString *key = [NSString stringWithFormat:@"%@|%@", m[@"type"], m[@"id"]];
            if ([seen containsObject:key]) continue;
            [seen addObject:key];
            [flat addObject:m];
        }
    }
    self.results = flat;
    if (self.pending <= 0 && flat.count == 0) {
        self.status = [NSString stringWithFormat:@"Sin resultados para “%@”.", self.query];
    }
    [self.tableView reloadData];
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return self.results.count > 0 ? self.results.count : 1;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return self.pending > 0
        ? [NSString stringWithFormat:@"Buscando en %ld catálogo(s)…", (long)self.pending]
        : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    static NSString *cid = @"searchCell";
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
    }
    cell.imageView.image = nil;

    if (self.results.count == 0) {
        cell.textLabel.text = self.status;
        cell.textLabel.numberOfLines = 0;
        cell.detailTextLabel.text = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.textLabel.numberOfLines = 1;

    NSDictionary *m = self.results[ip.row];
    cell.textLabel.text = m[@"name"];

    id info = m[@"releaseInfo"] ?: m[@"year"];
    NSString *infoStr = [info isKindOfClass:[NSString class]] ? info
                      : ([info isKindOfClass:[NSNumber class]] ? [info stringValue] : nil);
    NSString *typeLabel = [m[@"type"] isEqual:@"movie"] ? @"Película"
                        : ([m[@"type"] isEqual:@"series"] ? @"Serie" : m[@"type"]);
    NSMutableArray *parts = [NSMutableArray arrayWithObject:typeLabel ?: @""];
    if (infoStr.length) [parts addObject:infoStr];
    if ([m[@"_addon"] isKindOfClass:[NSString class]]) [parts addObject:m[@"_addon"]];
    cell.detailTextLabel.text = [parts componentsJoinedByString:@" · "];

    cell.tag = ip.row;
    NSString *poster = m[@"poster"];
    UIImage *cached = [NVImageLoader cachedPoster:poster];
    if (cached) {
        cell.imageView.image = cached;
    } else if ([poster isKindOfClass:[NSString class]]) {
        NSInteger row = ip.row;
        [NVImageLoader loadPoster:poster completion:^(UIImage *img) {
            UITableViewCell *c = [tv cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
            if (c && c.tag == row) { c.imageView.image = img; [c setNeedsLayout]; }
        }];
    }
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (self.results.count == 0) return;
    NSMutableDictionary *m = [self.results[ip.row] mutableCopy];
    NVDetailViewController *vc = [[NVDetailViewController alloc] initWithMeta:m];
    [self.navigationController pushViewController:vc animated:YES];
}

@end
