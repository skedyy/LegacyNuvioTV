// NVSyncSettings.h
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, NVSyncScope) {
    NVSyncScopeLibrary = 0,
    NVSyncScopeProgress,
    NVSyncScopeHistory,
    NVSyncScopeCollections,
    NVSyncScopeAddons
};

extern NSString *const NVSyncSettingsChangedNotification;

@interface NVSyncSettings : NSObject
+ (BOOL)isEnabled:(NVSyncScope)scope;
+ (void)setEnabled:(BOOL)enabled forScope:(NVSyncScope)scope;
+ (NSString *)titleForScope:(NVSyncScope)scope;
@end
