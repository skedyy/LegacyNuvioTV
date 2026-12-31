#import "NVLocalization.h"
#import "NVAppDelegate.h"
#import "NVTheme.h"
#import "NVIcons.h"
#import "NVHomeViewController.h"
#import "NVSearchViewController.h"
#import "NVHistoryViewController.h"
#import "NVAddonsViewController.h"
#import "NVSettingsViewController.h"
#import "NVAuth.h"
#import "NVSyncEngine.h"
#import "NVLibraryViewController.h"
#import "NVDownloadManager.h"

@interface NVTabBarController : UITabBarController
@end

@implementation NVTabBarController
- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }
- (UIViewController *)childViewControllerForStatusBarStyle { return nil; }
@end

@implementation NVAppDelegate

- (UINavigationController *)navWithRoot:(UIViewController *)vc title:(NSString *)title
                                   icon:(UIImage *)icon tag:(NSInteger)tag {
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.tabBarItem = [[UITabBarItem alloc] initWithTitle:title image:icon tag:tag];
    return nav;
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    [NVTheme applyAppearance];
    [[NVAuthManager shared] restore];
    [NVDownloadManager shared];
    [[NVSyncEngine shared] start];

    NVHomeViewController *home = [[NVHomeViewController alloc] initWithStyle:UITableViewStylePlain];
    NVSearchViewController *search = [[NVSearchViewController alloc] initWithStyle:UITableViewStylePlain];
    NVLibraryViewController *library = [[NVLibraryViewController alloc] init];
    NVAddonsViewController *addons = [[NVAddonsViewController alloc] initWithStyle:UITableViewStyleGrouped];
    NVSettingsViewController *settings = [[NVSettingsViewController alloc]
                                         initWithStyle:UITableViewStyleGrouped];

    NVTabBarController *tabs = [[NVTabBarController alloc] init];
    tabs.viewControllers = @[
        [self navWithRoot:home    title:NVL(@"tab.home")    icon:[NVIcons home]    tag:0],
        [self navWithRoot:search  title:NVL(@"tab.search")    icon:[NVIcons search]  tag:1],
        [self navWithRoot:library title:NVL(@"tab.library") icon:NVLibraryTabIcon() tag:2],
        [self navWithRoot:addons  title:NVL(@"tab.addons")    icon:[NVIcons addons]  tag:3],
        [self navWithRoot:settings title:NVL(@"tab.settings") icon:NVSettingsTabIcon() tag:4],
    ];

    self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    self.window.backgroundColor = [NVTheme background];
    self.window.rootViewController = tabs;
    [self.window makeKeyAndVisible];
    return YES;
}

#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 120000
- (void)application:(UIApplication *)application
handleEventsForBackgroundURLSession:(NSString *)identifier
  completionHandler:(void (^)(void))completionHandler {
    [[NVDownloadManager shared] handleEventsForBackgroundSession:completionHandler];
}
#else
- (void)application:(UIApplication *)application
handleEventsForBackgroundURLSession:(NSString *)identifier
  completionHandler:(void (^)())completionHandler {
    [[NVDownloadManager shared] handleEventsForBackgroundSession:completionHandler];
}
#endif

@end
