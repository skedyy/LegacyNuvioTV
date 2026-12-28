#import "NVThemedTableViewController.h"
#import "NVTheme.h"

@implementation NVThemedTableViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    [NVTheme styleTableView:self.tableView];
}

- (void)tableView:(UITableView *)tv willDisplayCell:(UITableViewCell *)cell
                                    forRowAtIndexPath:(NSIndexPath *)ip {
    [NVTheme styleCell:cell];
}

- (void)tableView:(UITableView *)tv willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    if ([view isKindOfClass:[UITableViewHeaderFooterView class]]) {
        UITableViewHeaderFooterView *h = (UITableViewHeaderFooterView *)view;
        h.textLabel.textColor = [NVTheme secondaryText];
        h.contentView.backgroundColor = [NVTheme background];
    }
}

- (void)tableView:(UITableView *)tv willDisplayFooterView:(UIView *)view forSection:(NSInteger)section {
    if ([view isKindOfClass:[UITableViewHeaderFooterView class]]) {
        UITableViewHeaderFooterView *f = (UITableViewHeaderFooterView *)view;
        f.textLabel.textColor = [NVTheme secondaryText];
        f.contentView.backgroundColor = [NVTheme background];
    }
}

@end
