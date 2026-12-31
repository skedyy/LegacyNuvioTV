// NVHLSResolver.m
#import "NVHLSResolver.h"

// Ancho de banda máximo que se elige en un master (bps). Por encima, el iPad mini 1 no da abasto.
static const double kMaxBandwidth = 4000000.0;

static NSError *NVHLSErr(NSString *text) {
    return [NSError errorWithDomain:@"NVHLS" code:1 userInfo:@{NSLocalizedDescriptionKey: text}];
}

// Valor de un atributo KEY=valor o KEY="valor" dentro de una línea #EXT-X-...
static NSString *NVHLSAttr(NSString *line, NSString *key) {
    NSString *pattern = [NSString stringWithFormat:@"(?:^|[:,])%@=(\"([^\"]*)\"|[^,]*)", key];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:NULL];
    NSTextCheckingResult *m = [re firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
    if (!m) return nil;
    NSRange r = [m rangeAtIndex:2];
    if (r.location == NSNotFound) r = [m rangeAtIndex:1];
    return [line substringWithRange:r];
}

static NSString *NVHLSAbsolute(NSString *ref, NSURL *base) {
    return [[NSURL URLWithString:ref relativeToURL:base] absoluteString];
}

static void NVHLSFetch(NSString *urlString, void (^done)(NSError *, NSString *, NSURL *)) {
    NSURL *u = [NSURL URLWithString:urlString];
    if (!u) {
        dispatch_async(dispatch_get_main_queue(), ^{ done(NVHLSErr(@"URL de playlist no válida"), nil, nil); });
        return;
    }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:u];
    req.timeoutInterval = 30;
    [[[NSURLSession sharedSession] dataTaskWithRequest:req
                                     completionHandler:^(NSData *d, NSURLResponse *resp, NSError *err) {
        NSError *e = err;
        NSString *text = nil;
        NSInteger code = [resp isKindOfClass:[NSHTTPURLResponse class]]
            ? [(NSHTTPURLResponse *)resp statusCode] : 0;
        if (!e && code != 200) e = NVHLSErr([NSString stringWithFormat:@"HTTP %ld al leer el playlist", (long)code]);
        if (!e && d) text = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
        if (!e && !text) e = NVHLSErr(@"El playlist no es texto UTF-8 válido");
        NSURL *final = resp.URL ?: u;
        dispatch_async(dispatch_get_main_queue(), ^{ done(e, text, final); });
    }] resume];
}

// Lee un playlist de medios: rechaza cifrado, fMP4 y directos, y devuelve los segmentos
static NSDictionary *NVHLSPlanFromMedia(NSString *text, NSURL *base, double bandwidth,
                                        NSArray *subs, NSError **err) {
    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
    NSArray *lines = [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];

    if ([text rangeOfString:@"#EXT-X-MAP"].location != NSNotFound) {
        if (err) *err = NVHLSErr(@"Segmentos fMP4 (EXT-X-MAP). Esta versión solo descarga MPEG-TS.");
        return nil;
    }
    for (NSString *raw in lines) {
        NSString *line = [raw stringByTrimmingCharactersInSet:ws];
        if (![line hasPrefix:@"#EXT-X-KEY"]) continue;
        NSString *method = NVHLSAttr(line, @"METHOD");
        if (method.length && ![method isEqualToString:@"NONE"]) {
            if (err) *err = NVHLSErr([NSString stringWithFormat:@"Vídeo cifrado (%@). No se puede descargar.", method]);
            return nil;
        }
    }
    if ([text rangeOfString:@"#EXT-X-ENDLIST"].location == NSNotFound) {
        if (err) *err = NVHLSErr(@"Es un directo (sin EXT-X-ENDLIST). No se puede descargar.");
        return nil;
    }

    NSMutableArray *segs = [NSMutableArray array];
    double total = 0;
    double pendingDur = 0;
    for (NSString *raw in lines) {
        NSString *line = [raw stringByTrimmingCharactersInSet:ws];
        if ([line hasPrefix:@"#EXTINF:"]) {
            NSString *d = [[[line substringFromIndex:8] componentsSeparatedByString:@","] firstObject];
            pendingDur = [d doubleValue];
            continue;
        }
        if (line.length == 0 || [line hasPrefix:@"#"]) continue;
        [segs addObject:NVHLSAbsolute(line, base)];
        total += pendingDur;
    }
    if (segs.count == 0) {
        if (err) *err = NVHLSErr(@"El playlist no tiene segmentos.");
        return nil;
    }
    double bps = bandwidth > 0 ? bandwidth : 1000000.0;
    return @{ @"segments": segs,
              @"bytes": @((long long)(total * bps / 8.0)),
              @"subs": subs ?: @[] };
}

@implementation NVHLSResolver

+ (void)resolveURL:(NSString *)url completion:(void (^)(NSError *, NSDictionary *))done {
    NVHLSFetch(url, ^(NSError *err, NSString *text, NSURL *final) {
        if (err) { done(err, nil); return; }

        // Ya es un playlist de medios
        if ([text rangeOfString:@"#EXT-X-STREAM-INF"].location == NSNotFound) {
            NSError *pe = nil;
            NSDictionary *plan = NVHLSPlanFromMedia(text, final, 0, @[], &pe);
            done(pe, plan);
            return;
        }

        // Master: recoge subtítulos integrados y las variantes
        NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
        NSArray *lines = [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
        NSMutableArray *subs = [NSMutableArray array];
        NSMutableArray *variants = [NSMutableArray array];

        for (NSUInteger i = 0; i < lines.count; i++) {
            NSString *line = [lines[i] stringByTrimmingCharactersInSet:ws];
            if ([line hasPrefix:@"#EXT-X-MEDIA:"] &&
                [NVHLSAttr(line, @"TYPE") isEqualToString:@"SUBTITLES"]) {
                NSString *uri = NVHLSAttr(line, @"URI");
                if (uri.length) {
                    [subs addObject:@{ @"url": NVHLSAbsolute(uri, final),
                                       @"lang": NVHLSAttr(line, @"LANGUAGE") ?: @"",
                                       @"name": NVHLSAttr(line, @"NAME") ?: @"" }];
                }
            } else if ([line hasPrefix:@"#EXT-X-STREAM-INF"]) {
                NSString *next = nil;
                for (NSUInteger j = i + 1; j < lines.count && !next; j++) {
                    NSString *l = [lines[j] stringByTrimmingCharactersInSet:ws];
                    if (l.length && ![l hasPrefix:@"#"]) next = l;
                }
                if (next) {
                    [variants addObject:@{ @"bw": @([NVHLSAttr(line, @"BANDWIDTH") doubleValue]),
                                           @"url": NVHLSAbsolute(next, final) }];
                }
            }
        }

        if (variants.count == 0) { done(NVHLSErr(@"El master no tiene variantes."), nil); return; }

        // La variante más alta que no supere el límite; si ninguna cabe, la más baja
        [variants sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            return [a[@"bw"] compare:b[@"bw"]];
        }];
        NSDictionary *chosen = variants.firstObject;
        for (NSDictionary *v in variants) {
            if ([v[@"bw"] doubleValue] <= kMaxBandwidth) chosen = v;
        }

        NSDictionary *pick = chosen;
        NVHLSFetch(pick[@"url"], ^(NSError *e2, NSString *vtext, NSURL *vfinal) {
            if (e2) { done(e2, nil); return; }
            NSError *pe = nil;
            NSDictionary *plan = NVHLSPlanFromMedia(vtext, vfinal, [pick[@"bw"] doubleValue], subs, &pe);
            done(pe, plan);
        });
    });
}

@end
