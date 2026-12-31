#import "NVSubtitles.h"
#import "NVAddonStore.h"

static NSError *NVSubErr(NSString *text) {
    return [NSError errorWithDomain:@"NVSubtitles" code:1
                           userInfo:@{NSLocalizedDescriptionKey: text}];
}

static double NVParseTime(NSString *s) {
    s = [[s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
         stringByReplacingOccurrencesOfString:@"," withString:@"."];
    if (s.length == 0) return -1;
    unichar c0 = [s characterAtIndex:0];
    if (c0 < '0' || c0 > '9') return -1;
    NSArray *p = [s componentsSeparatedByString:@":"];
    if (p.count == 3) return [p[0] doubleValue] * 3600 + [p[1] doubleValue] * 60 + [p[2] doubleValue];
    if (p.count == 2) return [p[0] doubleValue] * 60 + [p[1] doubleValue];
    return -1;
}

static NSInteger NVLangPriority(NSString *lang) {
    NSString *l = [lang lowercaseString];
    if ([l isEqualToString:@"es"] || [l isEqualToString:@"spa"] ||
        [l hasPrefix:@"es-"] || [l hasPrefix:@"es_"]) return 0;
    if ([l isEqualToString:@"en"] || [l isEqualToString:@"eng"] ||
        [l hasPrefix:@"en-"] || [l hasPrefix:@"en_"]) return 1;
    return 2;
}

static NSString *NVLangName(NSString *code) {
    static NSDictionary *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = @{ @"spa":@"es", @"eng":@"en", @"por":@"pt", @"fre":@"fr", @"fra":@"fr", @"ger":@"de",
                 @"deu":@"de", @"ita":@"it", @"rus":@"ru", @"jpn":@"ja", @"kor":@"ko", @"chi":@"zh",
                 @"zho":@"zh", @"ara":@"ar", @"pol":@"pl", @"tur":@"tr", @"dut":@"nl", @"nld":@"nl",
                 @"swe":@"sv", @"hin":@"hi", @"heb":@"he", @"ell":@"el", @"gre":@"el", @"cze":@"cs",
                 @"ces":@"cs", @"hun":@"hu", @"rum":@"ro", @"ron":@"ro", @"vie":@"vi", @"tha":@"th",
                 @"ind":@"id", @"ukr":@"uk", @"dan":@"da", @"fin":@"fi", @"nor":@"no", @"bul":@"bg",
                 @"hrv":@"hr", @"srp":@"sr", @"slv":@"sl", @"slk":@"sk", @"slo":@"sk", @"fas":@"fa",
                 @"per":@"fa", @"cat":@"ca" };
    });
    NSString *l = [code lowercaseString];
    NSString *two = map[l] ?: (l.length == 2 ? l : nil);
    if (two) {
        NSString *n = [[NSLocale localeWithLocaleIdentifier:@"es"]
                       displayNameForKey:NSLocaleIdentifier value:two];
        if (n.length) return [n capitalizedString];
    }
    return [code uppercaseString];
}

@implementation NVSubtitles

#pragma mark - Búsqueda de subtítulos

+ (void)fetchForType:(NSString *)type itemID:(NSString *)itemID
          completion:(void (^)(NSArray *))completion {
    NSArray *addons = [[NVAddonStore shared] subtitleAddonsForType:type itemID:itemID];
    if (addons.count == 0) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(@[]); });
        return;
    }
    NSCharacterSet *allowed = [NSCharacterSet URLPathAllowedCharacterSet];
    NSString *tp = [type stringByAddingPercentEncodingWithAllowedCharacters:allowed];
    NSString *ip = [itemID stringByAddingPercentEncodingWithAllowedCharacters:allowed];

    NSMutableArray *all = [NSMutableArray array];
    __block NSInteger pending = (NSInteger)addons.count;

    void (^finishOne)(NSArray *) = ^(NSArray *found) {   // siempre en el hilo principal
        [all addObjectsFromArray:found];
        if (--pending > 0) return;
        [all sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            NSInteger pa = NVLangPriority(a[@"lang"]), pb = NVLangPriority(b[@"lang"]);
            if (pa != pb) return pa < pb ? NSOrderedAscending : NSOrderedDescending;
            NSComparisonResult r = [a[@"langName"] localizedCaseInsensitiveCompare:b[@"langName"]];
            if (r != NSOrderedSame) return r;
            return [a[@"addon"] localizedCaseInsensitiveCompare:b[@"addon"]];
        }];
        completion(all);
    };

    for (NSDictionary *a in addons) {
        NSString *addonName = a[@"name"];
        NSURL *url = [NSURL URLWithString:
            [NSString stringWithFormat:@"%@/subtitles/%@/%@.json", a[@"base"], tp, ip]];
        if (!url) { finishOne(@[]); continue; }

        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
        req.timeoutInterval = 20;
        [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];

        [[[NSURLSession sharedSession] dataTaskWithRequest:req
            completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            NSMutableArray *found = [NSMutableArray array];
            if (!err && data && [(NSHTTPURLResponse *)resp statusCode] == 200) {
                id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                id subs = [json isKindOfClass:[NSDictionary class]] ? json[@"subtitles"] : nil;
                if ([subs isKindOfClass:[NSArray class]]) {
                    for (id item in subs) {
                        if (![item isKindOfClass:[NSDictionary class]]) continue;
                        NSString *u = item[@"url"];
                        if (![u isKindOfClass:[NSString class]] ||
                            !([u hasPrefix:@"http://"] || [u hasPrefix:@"https://"])) continue;
                        NSString *lang = [item[@"lang"] isKindOfClass:[NSString class]] ? item[@"lang"] : @"?";
                        NSString *ext = [[[[NSURL URLWithString:u] path] pathExtension] lowercaseString];
                        if (ext.length == 0 || ext.length > 4) ext = @"srt";
                        [found addObject:@{ @"url": u, @"lang": lang, @"langName": NVLangName(lang),
                                            @"addon": addonName ?: @"", @"fmt": ext }];
                    }
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{ finishOne(found); });
        }] resume];
    }
}

#pragma mark - Descarga

+ (void)downloadURL:(NSString *)urlString
         completion:(void (^)(NSData *, NSString *, NSError *))completion {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, nil, NVSubErr(@"URL de subtítulos no válida")); });
        return;
    }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.timeoutInterval = 30;

    [[[NSURLSession sharedSession] dataTaskWithRequest:req
        completionHandler:^(NSData *d, NSURLResponse *resp, NSError *err) {
        NSError *fail = nil;
        NSString *path = nil;
        if (err) {
            fail = err;
        } else if ([(NSHTTPURLResponse *)resp statusCode] != 200) {
            fail = NVSubErr([NSString stringWithFormat:@"El servidor respondió HTTP %ld",
                             (long)[(NSHTTPURLResponse *)resp statusCode]]);
        } else if (d.length == 0 || d.length > 5 * 1024 * 1024) {
            fail = NVSubErr(@"Archivo de subtítulos vacío o demasiado grande");
        } else {
            NSString *ext = [[[url path] pathExtension] lowercaseString];
            if (ext.length == 0 || ext.length > 4) ext = @"srt";
            path = [NSTemporaryDirectory() stringByAppendingPathComponent:
                    [NSString stringWithFormat:@"nv_sub_%u.%@", arc4random(), ext]];
            if (![d writeToFile:path atomically:YES]) {
                fail = NVSubErr(@"No se pudo guardar el archivo temporal");
                path = nil;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(fail ? nil : d, path, fail); });
    }] resume];
}

#pragma mark - Parser SRT / VTT

+ (NSString *)decode:(NSData *)data {
    const uint8_t *b = data.bytes;
    NSUInteger n = data.length;
    NSString *s = nil;
    if (n >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) {
        s = [[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(3, n - 3)]
                                  encoding:NSUTF8StringEncoding];
    } else if (n >= 2 && ((b[0] == 0xFF && b[1] == 0xFE) || (b[0] == 0xFE && b[1] == 0xFF))) {
        s = [[NSString alloc] initWithData:data encoding:NSUTF16StringEncoding];
    }
    if (!s) s = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!s) s = [[NSString alloc] initWithData:data encoding:NSWindowsCP1252StringEncoding];
    if (!s) s = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
    return s;
}

+ (NSArray *)parseCuesFromData:(NSData *)data {
    NSString *text = [self decode:data];
    if (text.length == 0) return @[];
    text = [text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    text = [text stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
    NSArray *lines = [text componentsSeparatedByString:@"\n"];

    NSRegularExpression *tags = [NSRegularExpression
        regularExpressionWithPattern:@"<[^>]*>|\\{\\\\[^}]*\\}" options:0 error:nil];
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];

    NSMutableArray *cues = [NSMutableArray array];
    NSUInteger i = 0;
    while (i < lines.count) {
        NSString *line = lines[i];
        NSRange arrow = [line rangeOfString:@"-->"];
        if (arrow.location == NSNotFound) { i++; continue; }

        double s = NVParseTime([line substringToIndex:arrow.location]);
        NSString *rest = [[line substringFromIndex:arrow.location + 3] stringByTrimmingCharactersInSet:ws];
        NSRange sp = [rest rangeOfString:@" "];
        if (sp.location != NSNotFound) rest = [rest substringToIndex:sp.location];
        double e = NVParseTime(rest);
        i++;

        NSMutableArray *tl = [NSMutableArray array];
        while (i < lines.count && [[lines[i] stringByTrimmingCharactersInSet:ws] length] > 0) {
            [tl addObject:lines[i]];
            i++;
        }
        if (s < 0 || e < s || tl.count == 0) continue;

        NSString *t = [tl componentsJoinedByString:@"\n"];
        t = [tags stringByReplacingMatchesInString:t options:0 range:NSMakeRange(0, t.length) withTemplate:@""];
        t = [t stringByReplacingOccurrencesOfString:@"&nbsp;" withString:@" "];
        t = [t stringByReplacingOccurrencesOfString:@"&lt;" withString:@"<"];
        t = [t stringByReplacingOccurrencesOfString:@"&gt;" withString:@">"];
        t = [t stringByReplacingOccurrencesOfString:@"&quot;" withString:@"\""];
        t = [t stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
        t = [t stringByTrimmingCharactersInSet:ws];
        if (t.length == 0) continue;
        [cues addObject:@{ @"s": @(s), @"e": @(e), @"t": t }];
    }
    [cues sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"s"] compare:b[@"s"]];
    }];
    return cues;
}

+ (NSString *)textAtTime:(double)t cues:(NSArray *)cues {
    NSInteger lo = 0, hi = (NSInteger)cues.count - 1, idx = -1;
    while (lo <= hi) {
        NSInteger mid = (lo + hi) / 2;
        if ([cues[mid][@"s"] doubleValue] <= t) { idx = mid; lo = mid + 1; }
        else { hi = mid - 1; }
    }
    for (NSInteger k = idx; k >= 0 && k > idx - 4; k--) {
        NSDictionary *c = cues[k];
        if (t >= [c[@"s"] doubleValue] && t <= [c[@"e"] doubleValue]) return c[@"t"];
    }
    return nil;
}

@end
