#import "NVAddonsViewController.h"
#import "NVAddonStore.h"

static NSString *const kImportPath = @"/var/mobile/Documents/addons.txt";
@interface NVAddonsViewController ()
@property (nonatomic, assign) BOOL busy;
@end

@implementation NVAddonsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Addons";

    UIBarButtonItem *add = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                             target:self action:@selector(promptAdd)];
    UIBarButtonItem *imp = [[UIBarButtonItem alloc]
        initWithTitle:@"Importar" style:UIBarButtonItemStylePlain
               target:self action:@selector(importFromFile)];
    self.navigationItem.rightBarButtonItems = @[add, imp];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (void)promptAdd {
    if (self.busy) return;
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Añadir addon"
                         message:@"Pega la URL del manifest (https:// o stremio://)"
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"https://…/manifest.json";
        tf.keyboardType = UIKeyboardTypeURL;
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancelar"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Añadir"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
        UITextField *tf = weakAlert.textFields.firstObject;
        [self addFromString:tf.text ?: @""];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)addFromString:(NSString *)text {
    self.busy = YES;
    self.title = @"Comprobando…";
    [[NVAddonStore shared] addAddonFromString:text completion:^(NSError *err) {
        self.busy = NO;
        self.title = @"Addons";
        [self.tableView reloadData];
        if (err) {
            UIAlertController *e = [UIAlertController alertControllerWithTitle:@"No se pudo añadir"
                                                                       message:err.localizedDescription
                                                                preferredStyle:UIAlertControllerStyleAlert];
            [e addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:e animated:YES completion:nil];
        }
    }];
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    NSUInteger n = [NVAddonStore shared].addons.count;
    return n > 0 ? n : 1;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    static NSString *cid = @"addonCell";
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                      reuseIdentifier:cid];
    }
    NSArray *addons = [NVAddonStore shared].addons;
    if (addons.count == 0) {
        cell.textLabel.text = @"Sin addons. Toca + para añadir uno.";
        cell.detailTextLabel.text = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    NSDictionary *a = addons[ip.row];
    NSString *host = [[NSURL URLWithString:a[@"base"]] host] ?: @"";
    NSString *ver = [a[@"version"] length] ? [@"v" stringByAppendingString:a[@"version"]] : @"";
    cell.textLabel.text = a[@"name"];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@  %@", host, ver];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}

- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip {
    return [NVAddonStore shared].addons.count > 0;
}

- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style
                                      forRowAtIndexPath:(NSIndexPath *)ip {
    if (style == UITableViewCellEditingStyleDelete) {
        [[NVAddonStore shared] removeAddonAtIndex:ip.row];
        [tv reloadData];
    }
}

- (void)showMessage:(NSString *)msg title:(NSString *)title {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title
                                                               message:msg
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)importFromFile {
    if (self.busy) return;
    NSString *txt = [NSString stringWithContentsOfFile:kImportPath
                                              encoding:NSUTF8StringEncoding error:nil];
    if (!txt) {
        [self showMessage:@"No encuentro /var/mobile/Documents/addons.txt" title:@"Importar"];
        return;
    }
    NSMutableArray *urls = [NSMutableArray array];
    for (NSString *line in [txt componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSString *t = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (t.length > 0 && ![t hasPrefix:@"#"]) [urls addObject:t];
    }
    if (urls.count == 0) {
        [self showMessage:@"El archivo no tiene URLs" title:@"Importar"];
        return;
    }
    self.busy = YES;
    self.title = @"Importando…";
    [self importURLs:urls index:0 ok:0 failures:[NSMutableArray array]];
}

- (void)importURLs:(NSArray *)urls index:(NSUInteger)i ok:(NSUInteger)ok failures:(NSMutableArray *)fails {
    if (i >= urls.count) {
        self.busy = NO;
        self.title = @"Addons";
        [self.tableView reloadData];
        if (fails.count == 0) {
            [[NSFileManager defaultManager] removeItemAtPath:kImportPath error:nil];
        }
        NSString *msg = [NSString stringWithFormat:@"Añadidos: %lu de %lu", (unsigned long)ok, (unsigned long)urls.count];
        if (fails.count > 0) {
            msg = [msg stringByAppendingFormat:@"\n\nFallos:\n%@", [fails componentsJoinedByString:@"\n"]];
        } else {
            msg = [msg stringByAppendingString:@"\n\nArchivo borrado del iPad."];
        }
        [self showMessage:msg title:@"Importar"];
        return;
    }
    [[NVAddonStore shared] addAddonFromString:urls[i] completion:^(NSError *e) {
        NSUInteger newOk = ok;
        if (e) {
            [fails addObject:[NSString stringWithFormat:@"Línea %lu: %@",
                              (unsigned long)(i + 1), e.localizedDescription]];
        } else {
            newOk++;
        }
        [self importURLs:urls index:i + 1 ok:newOk failures:fails];
    }];
}

@end
