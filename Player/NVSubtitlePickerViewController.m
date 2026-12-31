#import "NVSubtitlePickerViewController.h"

@implementation NVSubtitlePickerViewController {
    NSArray *_groups;   // @[ @{ @"name", @"items" } ]
}

- (instancetype)initWithSubtitles:(NSArray *)subs {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        NSMutableArray *groups = [NSMutableArray array];
        NSMutableDictionary *index = [NSMutableDictionary dictionary];
        for (NSDictionary *s in subs) {            // ya viene ordenado por idioma
            NSString *name = s[@"langName"];
            NSMutableDictionary *g = index[name];
            if (!g) {
                g = [@{ @"name": name, @"items": [NSMutableArray array] } mutableCopy];
                index[name] = g;
                [groups addObject:g];
            }
            [g[@"items"] addObject:s];
        }
        _groups = groups;
        self.title = @"Subtítulos externos";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Cancelar" style:UIBarButtonItemStylePlain
                                        target:self action:@selector(cancelTapped)];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Quitar" style:UIBarButtonItemStylePlain
                                        target:self action:@selector(removeTapped)];
}

- (void)cancelTapped {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)removeTapped {
    void (^cb)(NSDictionary *) = self.onPick;
    [self dismissViewControllerAnimated:YES completion:^{ if (cb) cb(nil); }];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv {
    return _groups.count > 0 ? _groups.count : 1;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return _groups.count > 0 ? [_groups[s][@"items"] count] : 0;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (_groups.count == 0) return @"Sin subtítulos";
    return [NSString stringWithFormat:@"%@ (%lu)", _groups[s][@"name"],
            (unsigned long)[_groups[s][@"items"] count]];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    static NSString *cid = @"subCell";
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:cid];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:cid];
    NSDictionary *s = _groups[ip.section][@"items"][ip.row];
    cell.textLabel.text = [NSString stringWithFormat:@"%@ #%ld", s[@"addon"], (long)ip.row + 1];
    cell.detailTextLabel.text = [s[@"fmt"] uppercaseString];
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *s = _groups[ip.section][@"items"][ip.row];
    void (^cb)(NSDictionary *) = self.onPick;
    [self dismissViewControllerAnimated:YES completion:^{ if (cb) cb(s); }];
}

@end
