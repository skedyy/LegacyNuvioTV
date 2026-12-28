#import "NVSyncEngine.h"
#import "NVSyncClient.h"
#import "NVSyncSettings.h"
#import "NVAuth.h"
#import "NVHistoryStore.h"
#import "NVLibraryStore.h"
#import <UIKit/UIKit.h>
#import "NVAddonStore.h"

static const NSInteger kRemoteProfileId = 1;   // perfil principal de la cuenta
static const NSInteger kPageSize = 200;
static NSString *const kLastProgressPushKey = @"nv.sync.lastProgressPush";
static NSString *const kLastWatchedPushKey = @"nv.sync.lastWatchedPush";
static NSString *const kAddonsDisabledKey = @"nv.sync.addonsDisabled";
static NSString *const kAddonsSignatureKey = @"nv.sync.addonsSignature";

static NSNumber *NVNumber(id v) {
    return [v isKindOfClass:[NSNumber class]] ? v : nil;
}

static NSString *const kPendingWatchedKey = @"nv.sync.pendingWatched";

static NSString *NVRowKey(NSDictionary *row) {
    return [NSString stringWithFormat:@"%@|%@|%@",
            row[@"content_id"], row[@"season"] ?: @"", row[@"episode"] ?: @""];
}

static NSDictionary *NVDeleteKey(NSDictionary *row) {
    NSMutableDictionary *k = [NSMutableDictionary dictionaryWithObject:row[@"content_id"] forKey:@"content_id"];
    if (row[@"season"]) k[@"season"] = row[@"season"];
    if (row[@"episode"]) k[@"episode"] = row[@"episode"];
    return k;
}

@interface NVSyncEngine ()
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) BOOL inFlight;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, assign) BOOL addonsPulled;
@property (nonatomic, assign) BOOL libraryPulled;
@end

@implementation NVSyncEngine

+ (instancetype)shared {
    static NVSyncEngine *e;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ e = [[NVSyncEngine alloc] init]; });
    return e;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self.timer invalidate];
}

- (void)start {
    if (self.started) return;
    self.started = YES;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(authChanged)
               name:NVAuthStateChangedNotification object:nil];
    [nc addObserver:self selector:@selector(settingsChanged)
               name:NVSyncSettingsChangedNotification object:nil];
    [nc addObserver:self selector:@selector(appActive)
               name:UIApplicationDidBecomeActiveNotification object:nil];
    [nc addObserver:self selector:@selector(appResigning)
               name:UIApplicationWillResignActiveNotification object:nil];
    self.timer = [NSTimer scheduledTimerWithTimeInterval:120 target:self
                                                selector:@selector(syncNow)
                                                userInfo:nil repeats:YES];
    [self syncNow];
}

- (void)authChanged {
    if ([NVAuthManager shared].state == NVAuthStateSignedIn) [self syncNow];
}

- (void)settingsChanged { [self syncNow]; }
- (void)appActive       { [self syncNow]; }

- (void)appResigning {
    // Sube el progreso antes de que la app se suspenda
    [self pushProgress:^{
        [self pushWatched:^{}];
    }];
}

#pragma mark - Orquestación

- (void)syncNow {
    NVAuthManager *auth = [NVAuthManager shared];
    if (auth.state != NVAuthStateSignedIn || self.inFlight) return;
    self.inFlight = YES;

    [auth refreshSessionIfNeeded:^(BOOL ok) {
        if ([NVAuthManager shared].state != NVAuthStateSignedIn) {
            self.inFlight = NO;
            return;
        }
        self.libraryPulled = NO;
        [self flushPendingWatched:^{
            [self pullLibrary:^{
                [self pullProgress:^{
                    [self pullWatched:^{
                        [self pullCollections:^{
                            [self pullAddons:^{
                                [self pushAddons:^{
                                    [self pushLibrary:^{
                                        [self pushProgress:^{
                                            [self pushWatched:^{
                                                self.inFlight = NO;
                                            }];
                                        }];
                                    }];
                                }];
                            }];
                        }];
                    }];
                }];
            }];
        }];
    }];
}

#pragma mark - Biblioteca (solo lectura por ahora)

- (void)pullLibrary:(void (^)(void))next {
    if (![NVSyncSettings isEnabled:NVSyncScopeLibrary]) { next(); return; }
    [self pullLibraryFrom:0 acc:[NSMutableArray array] next:next];
}

- (void)pullLibraryFrom:(NSInteger)offset acc:(NSMutableArray *)acc next:(void (^)(void))next {
    NSDictionary *params = @{ @"p_profile_id": @(kRemoteProfileId),
                              @"p_limit": @(kPageSize),
                              @"p_offset": @(offset) };
    [NVSyncClient rpc:@"sync_pull_library" params:params completion:^(id json, NSError *err) {
        if (err || ![json isKindOfClass:[NSArray class]]) { next(); return; }
        [acc addObjectsFromArray:json];
        if ([json count] < kPageSize) {
            [[NVLibraryStore shared] applyCloudRows:acc];
            self.libraryPulled = YES;
            next();
        } else {
            [self pullLibraryFrom:offset + kPageSize acc:acc next:next];
        }
    }];
}

#pragma mark - Progreso

- (void)pullProgress:(void (^)(void))next {
    if (![NVSyncSettings isEnabled:NVSyncScopeProgress]) { next(); return; }
    NSDictionary *params = @{ @"p_profile_id": @(kRemoteProfileId) };
    [NVSyncClient rpc:@"sync_pull_watch_progress" params:params completion:^(id json, NSError *err) {
        if (!err && [json isKindOfClass:[NSArray class]]) {
            for (NSDictionary *r in json) {
                NSString *videoID = r[@"video_id"];
                if (![videoID isKindOfClass:[NSString class]]) continue;
                double pos = [r[@"position"] doubleValue] / 1000.0;
                double dur = [r[@"duration"] doubleValue] / 1000.0;
                NSTimeInterval ts = [r[@"last_watched"] doubleValue] / 1000.0;
                BOOL watched = dur > 0 && pos >= dur * 0.92;
                [[NVHistoryStore shared] mergeRemoteProgressForItemID:videoID
                                                                  pos:pos
                                                                  dur:dur
                                                              watched:watched
                                                                   ts:ts];
            }
        }
        next();
    }];
}

- (void)pushProgress:(void (^)(void))done {
    if (![NVSyncSettings isEnabled:NVSyncScopeProgress]) { done(); return; }

    NSDictionary *snapshot = [[NVHistoryStore shared] progressSnapshot];
    NSTimeInterval lastPush = [[NSUserDefaults standardUserDefaults] doubleForKey:kLastProgressPushKey];

    // Busca el título (id, tipo, temporada, episodio) de cada itemID
    NSMutableDictionary *byItem = [NSMutableDictionary dictionary];
    for (NSDictionary *e in [[NVHistoryStore shared] entries]) {
        NSString *itemID = e[@"itemID"];
        if (itemID.length && !byItem[itemID]) byItem[itemID] = e;
    }

    NSMutableArray *entries = [NSMutableArray array];
    NSTimeInterval newest = lastPush;
    for (NSString *itemID in snapshot) {
        NSDictionary *p = snapshot[itemID];
        NSTimeInterval ts = [p[@"ts"] doubleValue];
        if (ts <= lastPush) continue;             // ya subido
        NSDictionary *e = byItem[itemID];
        if (!e) continue;                         // sin título asociado no se puede subir

        NSString *cid = e[@"id"];
        NSString *ctype = e[@"type"];
        NSNumber *s = NVNumber(e[@"season"]);
        NSNumber *ep = NVNumber(e[@"episode"]);

        NSMutableDictionary *row = [NSMutableDictionary dictionaryWithDictionary:@{
            @"content_id": cid,
            @"content_type": ctype,
            @"video_id": itemID,
            @"position": @((int64_t)([p[@"pos"] doubleValue] * 1000)),
            @"duration": @((int64_t)([p[@"dur"] doubleValue] * 1000)),
            @"last_watched": @((int64_t)(ts * 1000)),
            @"progress_key": ep ? [NSString stringWithFormat:@"%@_s%@e%@", cid, s ?: @0, ep] : cid
        }];
        if (s) row[@"season"] = s;
        if (ep) row[@"episode"] = ep;
        [entries addObject:row];
        newest = MAX(newest, ts);
    }

    if (entries.count == 0) { done(); return; }

    NSDictionary *params = @{ @"p_entries": entries, @"p_profile_id": @(kRemoteProfileId) };
    [NVSyncClient rpc:@"sync_push_watch_progress" params:params completion:^(id json, NSError *err) {
        if (!err) {
            [[NSUserDefaults standardUserDefaults] setDouble:newest forKey:kLastProgressPushKey];
        }
        done();
    }];
}

#pragma mark - Historial (títulos marcados como vistos)

- (void)pullWatched:(void (^)(void))next {
    if (![NVSyncSettings isEnabled:NVSyncScopeHistory]) { next(); return; }
    [self pullWatchedPage:1 acc:[NSMutableArray array] next:next];
}

- (void)pullWatchedPage:(NSInteger)page acc:(NSMutableArray *)acc next:(void (^)(void))next {
    NSDictionary *params = @{ @"p_profile_id": @(kRemoteProfileId),
                              @"p_page": @(page),
                              @"p_page_size": @(kPageSize) };
    [NVSyncClient rpc:@"sync_pull_watched_items" params:params completion:^(id json, NSError *err) {
        if (err || ![json isKindOfClass:[NSArray class]]) { next(); return; }
        [acc addObjectsFromArray:json];
        if ([json count] < kPageSize) {
            for (NSDictionary *r in acc) {
                NSString *cid = r[@"content_id"];
                if (![cid isKindOfClass:[NSString class]]) continue;
                NSNumber *s = NVNumber(r[@"season"]);
                NSNumber *ep = NVNumber(r[@"episode"]);
                NSString *videoID = ep ? [NSString stringWithFormat:@"%@:%@:%@", cid, s ?: @0, ep] : cid;
                NSTimeInterval ts = [r[@"watched_at"] doubleValue] / 1000.0;
                [[NVHistoryStore shared] mergeRemoteProgressForItemID:videoID
                                                                  pos:0
                                                                  dur:0
                                                              watched:YES
                                                                   ts:ts];
            }
            next();
        } else {
            [self pullWatchedPage:page + 1 acc:acc next:next];
        }
    }];
}

#pragma mark - Colecciones (solo lectura por ahora)

- (void)pullCollections:(void (^)(void))next {
    if (![NVSyncSettings isEnabled:NVSyncScopeCollections]) { next(); return; }
    NSDictionary *params = @{ @"p_profile_id": @(kRemoteProfileId) };
    [NVSyncClient rpc:@"sync_pull_collections" params:params completion:^(id json, NSError *err) {
        if (!err && [json isKindOfClass:[NSArray class]] && [json count] > 0) {
            NSDictionary *row = [json firstObject];
            id blob = [row isKindOfClass:[NSDictionary class]] ? row[@"collections_json"] : nil;
            NSString *raw = nil;
            if ([blob isKindOfClass:[NSString class]]) {
                raw = blob;
            } else if (blob && ![blob isKindOfClass:[NSNull class]]) {
                NSData *d = [NSJSONSerialization dataWithJSONObject:blob options:0 error:NULL];
                if (d) raw = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
            }
            if (raw) [NVLibraryStore shared].collectionsRawJSON = raw;
        }
        next();
    }];
}

#pragma mark - Historial: subida de títulos vistos

- (void)pushWatched:(void (^)(void))done {
    if (![NVSyncSettings isEnabled:NVSyncScopeHistory]) { done(); return; }

    NSDictionary *snapshot = [[NVHistoryStore shared] progressSnapshot];
    NSTimeInterval lastPush = [[NSUserDefaults standardUserDefaults] doubleForKey:kLastWatchedPushKey];

    NSMutableDictionary *byItem = [NSMutableDictionary dictionary];
    for (NSDictionary *e in [[NVHistoryStore shared] entries]) {
        NSString *itemID = e[@"itemID"];
        if (itemID.length && !byItem[itemID]) byItem[itemID] = e;
    }

    NSMutableArray *items = [NSMutableArray array];
    NSTimeInterval newest = lastPush;
    for (NSString *itemID in snapshot) {
        NSDictionary *p = snapshot[itemID];
        if (![p[@"watched"] boolValue]) continue;          // solo lo marcado como visto
        NSTimeInterval ts = [p[@"ts"] doubleValue];
        if (ts <= lastPush) continue;                      // ya subido

        NSDictionary *e = byItem[itemID];
        if (!e) continue;

        NSString *ctype = e[@"type"];
        NSNumber *s = NVNumber(e[@"season"]);
        NSNumber *ep = NVNumber(e[@"episode"]);

        // Las series se suben por episodio, nunca como título completo
        if ([ctype isEqualToString:@"series"] && !ep) continue;

        [items addObject:@{
            @"content_id": e[@"id"],
            @"content_type": ctype,
            @"title": e[@"name"] ?: e[@"id"],
            @"season": s ?: [NSNull null],     // null explícito: así lo espera el servidor
            @"episode": ep ?: [NSNull null],
            @"watched_at": @((int64_t)(ts * 1000))
        }];
        newest = MAX(newest, ts);
    }

    if (items.count == 0) { done(); return; }

    NSDictionary *params = @{ @"p_items": items, @"p_profile_id": @(kRemoteProfileId) };
    [NVSyncClient rpc:@"sync_push_watched_items" params:params completion:^(id json, NSError *err) {
        if (!err) {
            [[NSUserDefaults standardUserDefaults] setDouble:newest forKey:kLastWatchedPushKey];
        }
        done();
    }];
}

#pragma mark - Addons

- (NSString *)baseFromRemoteURL:(NSString *)url {
    NSString *s = url;
    if ([s hasSuffix:@"/manifest.json"]) {
        s = [s substringToIndex:s.length - [@"/manifest.json" length]];
    }
    while (s.length > 0 && [s hasSuffix:@"/"]) {
        s = [s substringToIndex:s.length - 1];
    }
    return s;
}

- (NSString *)addonsSignature {
    NSMutableArray *parts = [NSMutableArray array];
    for (NSDictionary *a in [NVAddonStore shared].addons) {
        [parts addObject:a[@"base"] ?: @""];
    }
    return [parts componentsJoinedByString:@"|"];
}

- (void)pullAddons:(void (^)(void))next {
    self.addonsPulled = NO;
    if (![NVSyncSettings isEnabled:NVSyncScopeAddons]) { next(); return; }

    NSString *path = [NSString stringWithFormat:@"addons?select=*&profile_id=eq.%ld&order=sort_order",
                      (long)kRemoteProfileId];
    [NVSyncClient restGET:path completion:^(id json, NSError *err) {
        if (err || ![json isKindOfClass:[NSArray class]]) { next(); return; }
        NSArray *rows = json;
        self.addonsPulled = YES;   // respuesta válida, aunque esté vacía

        NSDictionary *sample = [rows firstObject];
        NSString *sampleURL = [sample[@"url"] isKindOfClass:[NSString class]] ? sample[@"url"] : nil;
        NSLog(@"[NVSync] addons remotos=%lu, formato con manifest.json=%d",
              (unsigned long)rows.count, (int)[sampleURL hasSuffix:@"/manifest.json"]);

        // Si la nube no tiene addons, no se borra nada local
        if (rows.count > 0) {
            NSMutableArray *enabledLocal = [NSMutableArray array];
            NSMutableArray *disabled = [NSMutableArray array];

            for (NSDictionary *r in rows) {
                NSString *url = r[@"url"];
                if (![url isKindOfClass:[NSString class]] || url.length == 0) continue;
                NSString *name = [r[@"name"] isKindOfClass:[NSString class]] ? r[@"name"] : @"";
                BOOL enabled = r[@"enabled"] ? [r[@"enabled"] boolValue] : YES;

                if (enabled) {
                    NSString *base = [self baseFromRemoteURL:url];
                    [enabledLocal addObject:@{ @"base": base, @"name": name,
                                               @"id": base, @"version": @"" }];
                } else {
                    // Se conservan para no borrarlos en la siguiente subida
                    [disabled addObject:@{ @"url": url, @"name": name }];
                }
            }

            [[NVAddonStore shared] replaceAddonsWithRemote:enabledLocal];
            [[NSUserDefaults standardUserDefaults] setObject:disabled forKey:kAddonsDisabledKey];
            [[NVAddonStore shared] loadManifests:^{}];
            [[NSUserDefaults standardUserDefaults] setObject:[self addonsSignature]
                                                      forKey:kAddonsSignatureKey];
        }
        next();
    }];
}

- (void)pushAddons:(void (^)(void))done {
    if (![NVSyncSettings isEnabled:NVSyncScopeAddons] || !self.addonsPulled) { done(); return; }

    NSString *sig = [self addonsSignature];
    NSString *last = [[NSUserDefaults standardUserDefaults] stringForKey:kAddonsSignatureKey];
    if ([sig isEqualToString:last ?: @""]) { done(); return; }

    NSMutableArray *rows = [NSMutableArray array];
    NSInteger order = 0;
    for (NSDictionary *a in [NVAddonStore shared].addons) {
        NSString *base = a[@"base"];
        if (base.length == 0) continue;
        [rows addObject:@{ @"url": [base stringByAppendingString:@"/manifest.json"],
                           @"name": a[@"name"] ?: @"",
                           @"enabled": @YES,
                           @"sort_order": @(order++) }];
    }
    for (NSDictionary *d in [[NSUserDefaults standardUserDefaults] arrayForKey:kAddonsDisabledKey]) {
        [rows addObject:@{ @"url": d[@"url"] ?: @"",
                           @"name": d[@"name"] ?: @"",
                           @"enabled": @NO,
                           @"sort_order": @(order++) }];
    }

    NSDictionary *params = @{ @"p_addons": rows, @"p_profile_id": @(kRemoteProfileId) };
    [NVSyncClient rpc:@"sync_push_addons" params:params completion:^(id json, NSError *err) {
        if (!err) {
            [[NSUserDefaults standardUserDefaults] setObject:sig forKey:kAddonsSignatureKey];
        }
        done();
    }];
}

#pragma mark - Vistos por episodio

- (void)setWatched:(BOOL)watched metaID:(NSString *)cid type:(NSString *)type
             title:(NSString *)title season:(NSNumber *)season episode:(NSNumber *)episode
            itemID:(NSString *)itemID {
    [[NVHistoryStore shared] setWatched:watched forItemID:itemID];

    NSMutableDictionary *row = [NSMutableDictionary dictionaryWithDictionary:@{
        @"content_id": cid ?: @"",
        @"content_type": type ?: @"series",
        @"title": title.length ? title : (cid ?: @""),
        @"watched_at": @((int64_t)([[NSDate date] timeIntervalSince1970] * 1000))
    }];
    if (season) row[@"season"] = season;
    if (episode) row[@"episode"] = episode;

    NSMutableArray *queue = [NSMutableArray arrayWithArray:
                             [[NSUserDefaults standardUserDefaults] arrayForKey:kPendingWatchedKey] ?: @[]];
    [queue addObject:@{@"set": @(watched), @"row": row}];
    [[NSUserDefaults standardUserDefaults] setObject:queue forKey:kPendingWatchedKey];

    [self flushPendingWatched:^{}];
}

- (void)flushPendingWatched:(void (^)(void))done {
    NSArray *queue = [[NSUserDefaults standardUserDefaults] arrayForKey:kPendingWatchedKey] ?: @[];
    if (queue.count == 0 || [NVAuthManager shared].session == nil) { done(); return; }

    // Solo cuenta el último estado de cada episodio
    NSMutableDictionary *last = [NSMutableDictionary dictionary];
    for (NSDictionary *op in queue) {
        last[NVRowKey(op[@"row"])] = op;
    }
    NSMutableArray *sets = [NSMutableArray array];
    NSMutableArray *unsets = [NSMutableArray array];
    for (NSDictionary *op in last.allValues) {
        if ([op[@"set"] boolValue]) {
            NSMutableDictionary *r = [NSMutableDictionary dictionaryWithDictionary:op[@"row"]];
            if (!r[@"season"]) r[@"season"] = [NSNull null];
            if (!r[@"episode"]) r[@"episode"] = [NSNull null];
            [sets addObject:r];
        }
        else [unsets addObject:NVDeleteKey(op[@"row"])];
    }

    NSUInteger snapshotCount = queue.count;
    void (^finish)(void) = ^{
        NSArray *now = [[NSUserDefaults standardUserDefaults] arrayForKey:kPendingWatchedKey] ?: @[];
        NSArray *rest = now.count > snapshotCount
            ? [now subarrayWithRange:NSMakeRange(snapshotCount, now.count - snapshotCount)]
            : @[];
        [[NSUserDefaults standardUserDefaults] setObject:rest forKey:kPendingWatchedKey];
        done();
    };

    void (^sendUnsets)(void) = ^{
        if (unsets.count == 0) { finish(); return; }
        NSDictionary *params = @{ @"p_keys": unsets, @"p_profile_id": @(kRemoteProfileId) };
        [NVSyncClient rpc:@"sync_delete_watched_items" params:params completion:^(id json, NSError *err) {
            if (err) { done(); return; }   // queda en cola para la siguiente vez
            finish();
        }];
    };

    if (sets.count == 0) { sendUnsets(); return; }
    NSDictionary *params = @{ @"p_items": sets, @"p_profile_id": @(kRemoteProfileId) };
    [NVSyncClient rpc:@"sync_push_watched_items" params:params completion:^(id json, NSError *err) {
        if (err) { done(); return; }
        sendUnsets();
    }];
}

#pragma mark - Biblioteca: subida

- (void)libraryChangedLocally {
    [self syncNow];
}

- (void)pushLibrary:(void (^)(void))done {
    NVLibraryStore *lib = [NVLibraryStore shared];
    if (![NVSyncSettings isEnabled:NVSyncScopeLibrary] || !self.libraryPulled || ![lib isDirty]) {
        done();
        return;
    }
    // sync_push_library reemplaza toda la biblioteca del perfil.
    // Solo se llega aquí después de una descarga correcta en este mismo ciclo.
    NSDictionary *params = @{ @"p_items": [lib rowsForPush], @"p_profile_id": @(kRemoteProfileId) };
    [NVSyncClient rpc:@"sync_push_library" params:params completion:^(id json, NSError *err) {
        if (!err) [[NVLibraryStore shared] markPushed];
        done();
    }];
}

@end
