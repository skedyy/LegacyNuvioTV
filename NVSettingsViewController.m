// NVSettingsViewController.m
#import "NVSettingsViewController.h"
#import "NVDeviceLoginViewController.h"
#import "NVAuth.h"
#import "NVSyncSettings.h"
#import "NVTheme.h"
#import <math.h>
#import "NVSyncSettings.h"

typedef NS_ENUM(NSInteger, NVSettingsSection) {
    NVSettingsSectionAccount = 0,
    NVSettingsSectionSync,
    NVSettingsSectionCount
};

UIImage *NVSettingsTabIcon(void) {
    CGSize size = CGSizeMake(26, 26);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    CGPoint c = CGPointMake(13, 13);

    UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(3, 3, 20, 20)];
    ring.lineWidth = 2.2;
    [[UIColor blackColor] setStroke];
    [ring stroke];

    for (int i = 0; i < 8; i++) {
        CGFloat a = i * M_PI / 4;
        UIBezierPath *tooth = [UIBezierPath bezierPath];
        [tooth moveToPoint:CGPointMake(c.x + 9.5 * cos(a), c.y + 9.5 * sin(a))];
        [tooth addLineToPoint:CGPointMake(c.x + 12 * cos(a), c.y + 12 * sin(a))];
        tooth.lineWidth = 2.2;
        [tooth stroke];
    }

    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

@implementation NVSettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Ajustes";
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(authChanged)
                                                 name:NVAuthStateChangedNotification
                                               object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)authChanged {
    [self.tableView reloadData];
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv {
    return NVSettingsSectionCount;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section {
    if (section == NVSettingsSectionAccount) {
        return [NVAuthManager shared].state == NVAuthStateSignedIn ? 2 : 1;
    }
    return NVSyncScopeAddons + 1;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)section {
    return section == NVSettingsSectionAccount ? @"Cuenta" : @"Sincronización";
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)section {
    if (section == NVSettingsSectionSync) {
        return @"Activa qué se sincroniza con tu cuenta de Nuvio. ";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    static NSString *ID = @"NVSettingsCell";
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:ID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:ID];
    }
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.detailTextLabel.text = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.textLabel.textColor = [UIColor whiteColor];

    NVAuthManager *auth = [NVAuthManager shared];
    BOOL signedIn = (auth.state == NVAuthStateSignedIn);

    if (ip.section == NVSettingsSectionAccount) {
        if (ip.row == 0 && signedIn) {
            cell.textLabel.text = @"Cuenta";
            cell.detailTextLabel.text = auth.session.email ?: auth.session.userId;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else if (ip.row == 0) {
            cell.textLabel.text = @"Iniciar sesión con código";
            cell.textLabel.textColor = [NVTheme accent];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            cell.textLabel.text = @"Cerrar sesión";
            cell.textLabel.textColor = [UIColor redColor];
        }
        return cell;
    }

    NVSyncScope scope = (NVSyncScope)ip.row;
    cell.textLabel.text = [NVSyncSettings titleForScope:scope];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;

    UISwitch *sw = [[UISwitch alloc] init];
    sw.on = [NVSyncSettings isEnabled:scope];
    sw.enabled = signedIn;
    sw.tag = ip.row;
    [sw addTarget:self action:@selector(syncSwitchChanged:)
 forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = sw;
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section != NVSettingsSectionAccount) return;

    NVAuthManager *auth = [NVAuthManager shared];
    if (auth.state == NVAuthStateSignedIn) {
        if (ip.row == 1) [self confirmSignOut];
        return;
    }
    if (ip.row == 0) [self presentLogin];
}

#pragma mark - Actions

- (void)presentLogin {
    NVDeviceLoginViewController *vc = [[NVDeviceLoginViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)confirmSignOut {
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:@"Cerrar sesión"
                                            message:@"Los datos guardados en este iPad se conservan."
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancelar"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cerrar sesión"
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *a) {
        [[NVAuthManager shared] signOut];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)syncSwitchChanged:(UISwitch *)sw {
    [NVSyncSettings setEnabled:sw.on forScope:(NVSyncScope)sw.tag];
}

@end
