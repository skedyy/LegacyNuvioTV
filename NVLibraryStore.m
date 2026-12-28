// NVLibraryStore.m
#import "NVLibraryStore.h"

static NSString *const kLibraryKey      = @"nv_library_v1";
static NSString *const kCollectionsKey  = @"nv_collections_raw_v1";
static NSString *const kDirtyKey        = @"nv_library_dirty_v1";
static NSString *const kRemovedKey      = @"nv_library_removed_v1";

NSString *const NVLibraryChangedNotification = @"NVLibraryChangedNotification";

static void NVPostChanged(void) {
    [[NSNotificationCenter defaultCenter] postNotificationName:NVLibraryChangedNotification object:nil];
}

@implementation NVLibraryStore

+ (instancetype)shared {
    static NVLibraryStore *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[NVLibraryStore alloc] init]; });
    return s;
}

#pragma mark - Almacenamiento

- (NSArray *)items {
    return [[NSUserDefaults standardUserDefaults] arrayForKey:kLibraryKey] ?: @[];
}

- (void)saveItems:(NSArray *)items {
    [[NSUserDefaults standardUserDefaults] setObject:items forKey:kLibraryKey];
    NVPostChanged();
}

- (NSArray *)removedIDs {
    return [[NSUserDefaults standardUserDefaults] arrayForKey:kRemovedKey] ?: @[];
}

- (void)setRemovedIDs:(NSArray *)ids {
    [[NSUserDefaults standardUserDefaults] setObject:ids forKey:kRemovedKey];
}

- (BOOL)isDirty {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kDirtyKey];
}

- (void)setDirty:(BOOL)dirty {
    [[NSUserDefaults standardUserDefaults] setBool:dirty forKey:kDirtyKey];
}

#pragma mark - Cambios locales

- (BOOL)containsID:(NSString *)itemID {
    for (NSDictionary *it in self.items) {
        if ([it[@"id"] isEqual:itemID]) return YES;
    }
    return NO;
}

- (void)addFromMeta:(NSDictionary *)meta {
    NSString *cid = [meta[@"id"] isKindOfClass:[NSString class]] ? meta[@"id"] : nil;
    if (cid.length == 0 || [self containsID:cid]) return;

    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    m[@"id"] = cid;
    m[@"type"] = [meta[@"type"] isKindOfClass:[NSString class]] ? meta[@"type"] : @"movie";
    m[@"name"] = [meta[@"name"] isKindOfClass:[NSString class]] ? meta[@"name"] : cid;
    for (NSString *k in @[@"poster", @"background", @"description"]) {
        if ([meta[k] isKindOfClass:[NSString class]]) m[k] = meta[k];
    }
    if ([meta[@"releaseInfo"] isKindOfClass:[NSString class]]) m[@"release_info"] = meta[@"releaseInfo"];
    if ([meta[@"imdbRating"] isKindOfClass:[NSNumber class]]) m[@"imdb_rating"] = meta[@"imdbRating"];
    if ([meta[@"genres"] isKindOfClass:[NSArray class]]) m[@"genres"] = meta[@"genres"];
    m[@"added_at"] = @([[NSDate date] timeIntervalSince1970]);

    NSMutableArray *items = [self.items mutableCopy];
    [items addObject:m];
    [self saveItems:items];

    NSMutableArray *removed = [self.removedIDs mutableCopy];
    [removed removeObject:cid];
    [self setRemovedIDs:removed];
    [self setDirty:YES];
}

- (void)removeID:(NSString *)itemID {
    NSMutableArray *items = [NSMutableArray array];
    for (NSDictionary *it in self.items) {
        if (![it[@"id"] isEqual:itemID]) [items addObject:it];
    }
    [self saveItems:items];

    NSMutableArray *removed = [self.removedIDs mutableCopy];
    if (![removed containsObject:itemID]) [removed addObject:itemID];
    [self setRemovedIDs:removed];
    [self setDirty:YES];
}

#pragma mark - Sincronización

// Convierte filas de Nuvio a diccionarios locales
- (NSArray *)localItemsFromCloud:(NSArray *)rows {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *r in rows) {
        NSString *cid = r[@"content_id"];
        NSString *ctype = r[@"content_type"];
        if (![cid isKindOfClass:[NSString class]] || ![ctype isKindOfClass:[NSString class]]) continue;

        NSMutableDictionary *m = [NSMutableDictionary dictionary];
        m[@"id"] = cid;
        m[@"type"] = ctype;
        NSString *name = r[@"name"];
        m[@"name"] = ([name isKindOfClass:[NSString class]] && name.length) ? name : cid;
        for (NSString *k in @[@"poster", @"background", @"description", @"release_info", @"status"]) {
            if ([r[k] isKindOfClass:[NSString class]]) m[k] = r[k];
        }
        if ([r[@"imdb_rating"] isKindOfClass:[NSNumber class]]) m[@"imdb_rating"] = r[@"imdb_rating"];
        if ([r[@"genres"] isKindOfClass:[NSArray class]]) m[@"genres"] = r[@"genres"];
        m[@"added_at"] = @([r[@"added_at"] doubleValue] / 1000.0);
        if ([r[@"status_updated_at"] isKindOfClass:[NSNumber class]]) {
            m[@"status_updated_at"] = @([r[@"status_updated_at"] doubleValue] / 1000.0);
        }
        [out addObject:m];
    }
    return out;
}

- (void)applyCloudRows:(NSArray *)rows {
    if (![self isDirty]) {
        // Sin cambios locales: la nube es la fuente de verdad
        [self saveItems:[self localItemsFromCloud:rows]];
        return;
    }

    // Hay cambios sin subir: se fusiona y no se borra nada local
    NSMutableArray *items = [self.items mutableCopy];
    NSMutableSet *have = [NSMutableSet set];
    for (NSDictionary *it in items) [have addObject:it[@"id"]];
    NSSet *removed = [NSSet setWithArray:self.removedIDs];

    for (NSDictionary *m in [self localItemsFromCloud:rows]) {
        NSString *cid = m[@"id"];
        if ([have containsObject:cid] || [removed containsObject:cid]) continue;
        [items addObject:m];
        [have addObject:cid];
    }
    [self saveItems:items];
}

- (NSArray *)rowsForPush {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *it in self.items) {
        NSMutableDictionary *r = [NSMutableDictionary dictionary];
        r[@"content_id"] = it[@"id"];
        r[@"content_type"] = it[@"type"];
        r[@"name"] = it[@"name"] ?: it[@"id"];
        r[@"poster"] = it[@"poster"] ?: [NSNull null];
        r[@"poster_shape"] = @"POSTER";
        r[@"background"] = it[@"background"] ?: [NSNull null];
        r[@"description"] = it[@"description"] ?: [NSNull null];
        r[@"release_info"] = it[@"release_info"] ?: [NSNull null];
        r[@"genres"] = it[@"genres"] ?: @[];
        r[@"addon_base_url"] = [NSNull null];
        r[@"added_at"] = @((int64_t)([it[@"added_at"] doubleValue] * 1000));
        if (it[@"imdb_rating"]) r[@"imdb_rating"] = it[@"imdb_rating"];
        if (it[@"status"]) {
            r[@"status"] = it[@"status"];
            r[@"status_updated_at"] = it[@"status_updated_at"]
                ? @((int64_t)([it[@"status_updated_at"] doubleValue] * 1000))
                : r[@"added_at"];
        }
        [out addObject:r];
    }
    return out;
}

- (void)markPushed {
    [self setDirty:NO];
    [self setRemovedIDs:@[]];
}

#pragma mark - Colecciones

- (NSString *)collectionsRawJSON {
    return [[NSUserDefaults standardUserDefaults] stringForKey:kCollectionsKey];
}

- (void)setCollectionsRawJSON:(NSString *)json {
    [[NSUserDefaults standardUserDefaults] setObject:json forKey:kCollectionsKey];
    NVPostChanged();
}

@end
