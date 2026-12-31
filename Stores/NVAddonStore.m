#import "NVAddonStore.h"

static NSString *const kAddonsKey = @"nv_addons";

@interface NVAddonStore ()
@property (nonatomic, strong) NSMutableArray *list;
@property (nonatomic, strong) NSDictionary *manifests; // base -> manifest
@property (nonatomic, assign, readwrite) NSUInteger revision;
@end

@implementation NVAddonStore

+ (instancetype)shared {
    static NVAddonStore *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[NVAddonStore alloc] init]; });
    return s;
}

- (instancetype)init {
    if ((self = [super init])) {
        NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:kAddonsKey];
        _list = saved ? [saved mutableCopy] : [NSMutableArray array];
        _manifests = @{};
    }
    return self;
}

- (NSArray *)addons { return [self.list copy]; }

- (void)save {
    [[NSUserDefaults standardUserDefaults] setObject:self.list forKey:kAddonsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)removeAddonAtIndex:(NSUInteger)index {
    if (index >= self.list.count) return;
    [self.list removeObjectAtIndex:index];
    self.revision++;
    [self save];
}

- (NSError *)errorWithText:(NSString *)text {
    return [NSError errorWithDomain:@"NVAddonStore" code:1
                           userInfo:@{NSLocalizedDescriptionKey: text}];
}

- (void)addAddonFromString:(NSString *)input completion:(void (^)(NSError *))completion {
    void (^finish)(NSError *) = ^(NSError *err) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(err); });
    };

    NSString *s = [input stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([s hasPrefix:@"stremio://"]) {
        s = [@"https://" stringByAppendingString:[s substringFromIndex:10]];
    }
    if (![s hasPrefix:@"https://"] && ![s hasPrefix:@"http://"]) {
        finish([self errorWithText:@"La URL debe empezar por https:// o stremio://"]);
        return;
    }

    NSURLComponents *c = [NSURLComponents componentsWithString:s];
    if (!c || c.host.length == 0) {
        finish([self errorWithText:@"URL no válida"]);
        return;
    }

    NSString *path = c.path ?: @"";
    if ([path hasSuffix:@"/manifest.json"]) {
        path = [path substringToIndex:path.length - [@"/manifest.json" length]];
    }
    while ([path hasSuffix:@"/"]) path = [path substringToIndex:path.length - 1];
    c.path = path;
    c.query = nil;
    c.fragment = nil;
    NSString *base = c.string;

    for (NSDictionary *a in self.list) {
        if ([a[@"base"] isEqualToString:base]) {
            finish([self errorWithText:@"Ese addon ya está añadido"]);
            return;
        }
    }

    NSURL *murl = [NSURL URLWithString:[base stringByAppendingString:@"/manifest.json"]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:murl];
    req.timeoutInterval = 20;
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];

    [[[NSURLSession sharedSession] dataTaskWithRequest:req
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *error) {
        if (error) {
            finish([self errorWithText:[NSString stringWithFormat:@"Error de red: %@ (%ld)",
                                        error.localizedDescription, (long)error.code]]);
            return;
        }
        NSInteger code = [(NSHTTPURLResponse *)resp statusCode];
        if (code != 200) {
            finish([self errorWithText:[NSString stringWithFormat:@"El servidor respondió HTTP %ld", (long)code]]);
            return;
        }
        id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (![json isKindOfClass:[NSDictionary class]] ||
            ![json[@"id"] isKindOfClass:[NSString class]] ||
            ![json[@"name"] isKindOfClass:[NSString class]]) {
            finish([self errorWithText:@"Eso no parece un manifest de addon válido"]);
            return;
        }
        NSString *version = [json[@"version"] isKindOfClass:[NSString class]] ? json[@"version"] : @"";
        NSDictionary *entry = @{ @"base": base, @"name": json[@"name"],
                                 @"id": json[@"id"], @"version": version };
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.list addObject:entry];
            self.revision++;
            [self save];
            if (completion) completion(nil);
        });
    }] resume];
}

#pragma mark - Manifests

- (void)loadManifests:(void (^)(void))completion {
    NSArray *addons = [self.list copy];
    if (addons.count == 0) {
        self.manifests = @{};
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(); });
        return;
    }

    dispatch_group_t group = dispatch_group_create();
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    NSObject *lock = [[NSObject alloc] init];

    for (NSDictionary *a in addons) {
        NSString *base = a[@"base"];
        NSURL *murl = [NSURL URLWithString:[base stringByAppendingString:@"/manifest.json"]];
        if (!murl) continue;
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:murl];
        req.timeoutInterval = 15;
        [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];

        dispatch_group_enter(group);
        [[[NSURLSession sharedSession] dataTaskWithRequest:req
            completionHandler:^(NSData *data, NSURLResponse *resp, NSError *error) {
            if (!error && data && [(NSHTTPURLResponse *)resp statusCode] == 200) {
                id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                if ([json isKindOfClass:[NSDictionary class]]) {
                    @synchronized (lock) { result[base] = json; }
                }
            }
            dispatch_group_leave(group);
        }] resume];
    }

    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        self.manifests = result;
        if (completion) completion();
    });
}

- (BOOL)catalogRequiresExtra:(NSDictionary *)c {
    id extra = c[@"extra"];
    if ([extra isKindOfClass:[NSArray class]]) {
        for (id e in extra) {
            if ([e isKindOfClass:[NSDictionary class]] && [e[@"isRequired"] isEqual:@YES]) return YES;
        }
    }
    id req = c[@"extraRequired"];
    if ([req isKindOfClass:[NSArray class]] && [req count] > 0) return YES;
    return NO;
}

- (NSArray *)catalogEntries {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *a in self.list) {
        NSDictionary *m = self.manifests[a[@"base"]];
        NSArray *cats = [m[@"catalogs"] isKindOfClass:[NSArray class]] ? m[@"catalogs"] : @[];
        for (id c in cats) {
            if (![c isKindOfClass:[NSDictionary class]]) continue;
            NSString *type = c[@"type"];
            NSString *cid = c[@"id"];
            if (![type isKindOfClass:[NSString class]] || ![cid isKindOfClass:[NSString class]]) continue;
            if ([self catalogRequiresExtra:c]) continue;
            NSString *cname = [c[@"name"] isKindOfClass:[NSString class]] ? c[@"name"] : cid;
            [out addObject:@{ @"base": a[@"base"], @"addon": a[@"name"],
                              @"type": type, @"id": cid, @"name": cname }];
        }
    }
    return out;
}

- (BOOL)manifest:(NSDictionary *)m supportsResource:(NSString *)res
            type:(NSString *)type itemID:(NSString *)iid {
    NSArray *resources = [m[@"resources"] isKindOfClass:[NSArray class]] ? m[@"resources"] : @[];
    NSArray *mTypes = [m[@"types"] isKindOfClass:[NSArray class]] ? m[@"types"] : nil;
    NSArray *mPrefixes = [m[@"idPrefixes"] isKindOfClass:[NSArray class]] ? m[@"idPrefixes"] : nil;

    for (id r in resources) {
        NSArray *types = mTypes;
        NSArray *prefixes = mPrefixes;
        if ([r isKindOfClass:[NSString class]]) {
            if (![r isEqualToString:res]) continue;
        } else if ([r isKindOfClass:[NSDictionary class]]) {
            if (![r[@"name"] isEqual:res]) continue;
            if ([r[@"types"] isKindOfClass:[NSArray class]]) types = r[@"types"];
            if ([r[@"idPrefixes"] isKindOfClass:[NSArray class]]) prefixes = r[@"idPrefixes"];
        } else {
            continue;
        }
        if (types && ![types containsObject:type]) continue;
        if (prefixes) {
            BOOL match = NO;
            for (id p in prefixes) {
                if ([p isKindOfClass:[NSString class]] && [iid hasPrefix:p]) { match = YES; break; }
            }
            if (!match) continue;
        }
        return YES;
    }
    return NO;
}

- (NSArray *)streamAddonsForType:(NSString *)type itemID:(NSString *)itemID {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *a in self.list) {
        NSDictionary *m = self.manifests[a[@"base"]];
        if (!m) continue;
        if ([self manifest:m supportsResource:@"stream" type:type itemID:itemID]) [out addObject:a];
    }
    return out;
}

- (NSArray *)searchCatalogEntries {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *a in self.list) {
        NSDictionary *m = self.manifests[a[@"base"]];
        NSArray *cats = [m[@"catalogs"] isKindOfClass:[NSArray class]] ? m[@"catalogs"] : @[];
        for (id c in cats) {
            if (![c isKindOfClass:[NSDictionary class]]) continue;
            NSString *type = c[@"type"];
            NSString *cid = c[@"id"];
            if (![type isKindOfClass:[NSString class]] || ![cid isKindOfClass:[NSString class]]) continue;

            BOOL supportsSearch = NO, otherRequired = NO;
            id extra = c[@"extra"];
            if ([extra isKindOfClass:[NSArray class]]) {
                for (id e in extra) {
                    if (![e isKindOfClass:[NSDictionary class]]) continue;
                    if ([e[@"name"] isEqual:@"search"]) supportsSearch = YES;
                    else if ([e[@"isRequired"] isEqual:@YES]) otherRequired = YES;
                }
            }
            id supported = c[@"extraSupported"];
            if ([supported isKindOfClass:[NSArray class]] && [supported containsObject:@"search"]) supportsSearch = YES;
            id req = c[@"extraRequired"];
            if ([req isKindOfClass:[NSArray class]]) {
                for (id r in req) if (![r isEqual:@"search"]) otherRequired = YES;
            }
            if (!supportsSearch || otherRequired) continue;

            NSString *cname = [c[@"name"] isKindOfClass:[NSString class]] ? c[@"name"] : cid;
            [out addObject:@{ @"base": a[@"base"], @"addon": a[@"name"],
                              @"type": type, @"id": cid, @"name": cname }];
        }
    }
    return out;
}

- (NSArray *)subtitleAddonsForType:(NSString *)type itemID:(NSString *)itemID {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *a in self.list) {
        NSDictionary *m = self.manifests[a[@"base"]];
        if (!m) continue;
        if ([self manifest:m supportsResource:@"subtitles" type:type itemID:itemID]) [out addObject:a];
    }
    return out;
}

- (void)replaceAddonsWithRemote:(NSArray *)items {
    self.list = [items mutableCopy];
    [[NSUserDefaults standardUserDefaults] setObject:self.list forKey:kAddonsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

@end
