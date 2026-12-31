// NVSubtitleSelectViewController.m
#import "NVSubtitleSelectViewController.h"
#import "NVTheme.h"

static const NSUInteger kMaxSelectedSubtitles = 4;

@interface NVSubtitleSelectViewController ()
@property (nonatomic, copy) NSArray *subs;                 // solo SRT/VTT
@property (nonatomic, strong) NSMutableSet *selected;      // índices en self.subs
@end

@implementation NVSubtitleSelectViewController

- (instancetype)initWithSubtitles:(NSArray *)subs {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        NSMutableArray *ok = [NSMutableArray array];
        for (NSDictionary *s in subs) {
            NSString *fmt = s[@"fmt"];
            if ([fmt isEqualToString:@"srt"] || [fmt isEqualToString:@"vtt"]) [ok addObject:s];
        }
        _subs = ok;
        _selected = [NSMutableSet set];
        self.title = @"Elegir subtítulos";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor = [NVTheme background];
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Cancelar" style:UIBarButtonItemStylePlain
                                        target:self action:@selector(cancelTapped)];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Descargar" style:UIBarButtonItemStyleDone
                                        target:self action:@selector(doneTapped)];
    [self updateTitle];
}

- (void)updateTitle {
    self.title = [NSString stringWithFormat:@"Subtítulos (%lu/%lu)",
                  (unsigned long)self.selected.count, (unsigned long)kMaxSelectedSubtitles];
}

- (void)cancelTapped {
    void (^cb)(NSArray *) = self.onDone;
    [self dismissViewControllerAnimated:YES completion:^{ if (cb) cb(nil); }];
}

- (void)doneTapped {
    NSMutableArray *chosen = [NSMutableArray array];
    for (NSNumber *i in [self.selected.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
        [chosen addObject:self.subs[i.unsignedIntegerValue]];
    }
    void (^cb)(NSArray *) = self.onDone;
    [self dismissViewControllerAnimated:YES completion:^{ if (cb) cb(chosen); }];
}

#pragma mark - Tabla

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv {
    return self.subs.count > 0 ? 1 : 1;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return self.subs.count > 0 ? self.subs.count : 1;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return self.subs.count > 0
        ? @"Se descargan los subtítulos marcados (máximo 4). Solo SRT y VTT."
        : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (self.subs.count == 0) {
        static NSString *eid = @"noSubs";
        UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:eid];
        if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:eid];
        c.textLabel.text = @"Ningún addon ofrece subtítulos SRT o VTT para este título.";
        c.textLabel.numberOfLines = 0;
        c.textLabel.textColor = [NVTheme secondaryText];
        c.backgroundColor = [NVTheme card];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }

    static NSString *cid = @"subSelect";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:cid];
    if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:cid];

    NSDictionary *s = self.subs[ip.row];
    c.backgroundColor = [NVTheme card];
    c.textLabel.text = [NSString stringWithFormat:@"%@ · %@", s[@"langName"], s[@"addon"]];
    c.textLabel.textColor = [UIColor whiteColor];
    c.detailTextLabel.text = [s[@"fmt"] uppercaseString];
    c.detailTextLabel.textColor = [NVTheme secondaryText];
    c.accessoryType = [self.selected containsObject:@(ip.row)]
        ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    c.selectionStyle = UITableViewCellSelectionStyleDefault;
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (self.subs.count == 0) return;

    NSNumber *key = @(ip.row);
    if ([self.selected containsObject:key]) {
        [self.selected removeObject:key];
    } else {
        if (self.selected.count >= kMaxSelectedSubtitles) {
            UIAlertController *a = [UIAlertController
                alertControllerWithTitle:@"Límite alcanzado"
                                 message:@"Puedes elegir hasta 4 subtítulos. Desmarca uno para cambiarlo."
                          preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:a animated:YES completion:nil];
            return;
        }
        [self.selected addObject:key];
    }
    [self updateTitle];
    [tv reloadRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationNone];
}

@end
