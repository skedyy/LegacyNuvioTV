#import "NVHistoryStore.h"

static NSString *const kEntriesKey  = @"nv_hist_entries_v1";
static NSString *const kProgressKey = @"nv_hist_progress_v1";

@interface NVHistoryStore ()
@property (nonatomic, strong) NSMutableArray *list;
@property (nonatomic, strong) NSMutableDictionary *progress;
@property (nonatomic, assign, readwrite) NSUInteger revision;
@end

@implementation NVHistoryStore

+ (instancetype)shared {
    static NVHistoryStore *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[NVHistoryStore alloc] init]; });
    return s;
}

- (instancetype)init {
    if ((self = [super init])) {
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        NSArray *e = [ud arrayForKey:kEntriesKey];
        NSDictionary *p = [ud dictionaryForKey:kProgressKey];
        _list = e ? [e mutableCopy] : [NSMutableArray array];
        _progress = p ? [p mutableCopy] : [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)save {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setObject:self.list forKey:kEntriesKey];
    [ud setObject:self.progress forKey:kProgressKey];
    [ud synchronize];
}

- (void)recordStartWithMeta:(NSDictionary *)meta itemID:(NSString *)itemID
                     season:(NSNumber *)season episode:(NSNumber *)episode {
    NSString *mid = meta[@"id"], *type = meta[@"type"];
    if (![mid isKindOfClass:[NSString class]] || ![type isKindOfClass:[NSString class]]) return;

    NSMutableDictionary *e = [NSMutableDictionary dictionary];
    e[@"id"] = mid;
    e[@"type"] = type;
    e[@"name"] = [meta[@"name"] isKindOfClass:[NSString class]] ? meta[@"name"] : @"";
    if ([meta[@"poster"] isKindOfClass:[NSString class]]) e[@"poster"] = meta[@"poster"];
    if ([meta[@"_base"] isKindOfClass:[NSString class]]) e[@"_base"] = meta[@"_base"];
    if (itemID) e[@"itemID"] = itemID;
    if (season) e[@"season"] = season;
    if (episode) e[@"episode"] = episode;
    e[@"ts"] = @([[NSDate date] timeIntervalSince1970]);

    for (NSUInteger i = 0; i < self.list.count; i++) {
        NSDictionary *o = self.list[i];
        if ([o[@"id"] isEqual:mid] && [o[@"type"] isEqual:type]) {
            [self.list removeObjectAtIndex:i];
            break;
        }
    }
    [self.list insertObject:e atIndex:0];
    while (self.list.count > 80) [self.list removeLastObject];
    self.revision++;
    [self save];
}

- (void)updatePosition:(double)pos duration:(double)dur forItemID:(NSString *)itemID {
    if (itemID.length == 0 || dur <= 0 || pos < 0) return;
    BOOL watched = pos >= dur * 0.92;
    self.progress[itemID] = @{ @"pos": @(pos), @"dur": @(dur), @"watched": @(watched),
                               @"ts": @([[NSDate date] timeIntervalSince1970]) };

    if (self.progress.count > 600) {
        NSArray *keys = [self.progress keysSortedByValueUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            return [a[@"ts"] compare:b[@"ts"]];
        }];
        for (NSUInteger i = 0; i < 100 && i < keys.count; i++) [self.progress removeObjectForKey:keys[i]];
    }
    self.revision++;
    [self save];
}

- (NSDictionary *)progressForItemID:(NSString *)itemID {
    if (itemID.length == 0) return nil;
    return self.progress[itemID];
}

- (double)resumePositionForItemID:(NSString *)itemID {
    NSDictionary *p = [self progressForItemID:itemID];
    if (!p || [p[@"watched"] boolValue]) return 0;
    double pos = [p[@"pos"] doubleValue], dur = [p[@"dur"] doubleValue];
    if (pos < 20) return 0;
    if (dur > 0 && pos > dur * 0.95) return 0;
    return pos;
}

- (NSArray *)entries { return [self.list copy]; }

- (NSArray *)unfinishedEntries {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *e in self.list) {
        NSString *iid = e[@"itemID"];
        NSDictionary *p = iid ? self.progress[iid] : nil;
        if (p && ![p[@"watched"] boolValue] && [p[@"pos"] doubleValue] > 20) [out addObject:e];
    }
    return out;
}

- (NSDictionary *)entryForType:(NSString *)type metaID:(NSString *)metaID {
    for (NSDictionary *e in self.list) {
        if ([e[@"id"] isEqual:metaID] && [e[@"type"] isEqual:type]) return e;
    }
    return nil;
}

- (void)removeEntryAtIndex:(NSUInteger)index {
    if (index >= self.list.count) return;
    [self.list removeObjectAtIndex:index];
    self.revision++;
    [self save];
}

- (void)clearAll {
    [self.list removeAllObjects];
    [self.progress removeAllObjects];
    self.revision++;
    [self save];
}

+ (NSString *)clock:(double)s {
    NSInteger t = (NSInteger)MAX(0, s);
    NSInteger h = t / 3600, m = (t % 3600) / 60, sec = t % 60;
    return h > 0 ? [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)h, (long)m, (long)sec]
                 : [NSString stringWithFormat:@"%ld:%02ld", (long)m, (long)sec];
}

- (void)mergeRemoteProgressForItemID:(NSString *)itemID pos:(double)pos dur:(double)dur
                              watched:(BOOL)watched ts:(NSTimeInterval)ts {
    if (itemID.length == 0) return;
    NSDictionary *local = self.progress[itemID];
    // Gana el dato más reciente. Nunca se borra nada desde aquí.
    if (local && [local[@"ts"] doubleValue] >= ts) return;
    self.progress[itemID] = @{ @"pos": @(pos), @"dur": @(dur),
                               @"watched": @(watched), @"ts": @(ts) };
    self.revision++;
    [self save];
}

- (NSDictionary *)progressSnapshot {
    return [self.progress copy];
}

- (void)setWatched:(BOOL)watched forItemID:(NSString *)itemID {
    if (itemID.length == 0) return;
    NSMutableDictionary *p = [NSMutableDictionary dictionaryWithDictionary:self.progress[itemID] ?: @{}];
    p[@"watched"] = @(watched);
    if (watched) {
        double dur = [p[@"dur"] doubleValue];
        if (dur > 0) p[@"pos"] = @(dur);
    }
    p[@"ts"] = @([[NSDate date] timeIntervalSince1970]);
    self.progress[itemID] = p;
    self.revision++;
    [self save];
}

@end
