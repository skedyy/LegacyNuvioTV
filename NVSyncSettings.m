// NVSyncSettings.m
#import "NVSyncSettings.h"

NSString *const NVSyncSettingsChangedNotification = @"NVSyncSettingsChangedNotification";

static NSString *NVSyncKey(NVSyncScope scope) {
    switch (scope) {
        case NVSyncScopeLibrary:     return @"nv.sync.library";
        case NVSyncScopeProgress:    return @"nv.sync.progress";
        case NVSyncScopeHistory:     return @"nv.sync.history";
        case NVSyncScopeCollections: return @"nv.sync.collections";
        case NVSyncScopeAddons:      return @"nv.sync.addons";
    }
    return @"nv.sync.unknown";
}

@implementation NVSyncSettings

+ (BOOL)isEnabled:(NVSyncScope)scope {
    return [[NSUserDefaults standardUserDefaults] boolForKey:NVSyncKey(scope)];
}

+ (void)setEnabled:(BOOL)enabled forScope:(NVSyncScope)scope {
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:NVSyncKey(scope)];
    [[NSNotificationCenter defaultCenter] postNotificationName:NVSyncSettingsChangedNotification
                                                        object:nil];
}

+ (NSString *)titleForScope:(NVSyncScope)scope {
    switch (scope) {
        case NVSyncScopeLibrary:     return @"Biblioteca";
        case NVSyncScopeProgress:    return @"Progreso";
        case NVSyncScopeHistory:     return @"Historial";
        case NVSyncScopeCollections: return @"Listas y colecciones";
        case NVSyncScopeAddons:      return @"Addons";
    }
    return @"";
}

@end
