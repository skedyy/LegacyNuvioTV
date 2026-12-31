// NVDownloadManager.m
#import "NVDownloadManager.h"
#import "NVSubtitles.h"
#import "NVHLSResolver.h"

NSString *const NVDownloadsChangedNotification = @"NVDownloadsChangedNotification";

static NSString *const kSessionIdentifier = @"com.skedtz.legacynuviotv.downloads";
static NSString *const kIndexFileName     = @"index.json";
static NSString *const kStateDownloading  = @"downloading";
static NSString *const kStateCompleted    = @"completed";
static NSString *const kStateFailed       = @"failed";
static NSString *const kHLSTaskPrefix     = @"hls|";
static const long long kMinFreeBytes      = 300LL * 1024 * 1024;
static const long long kNotifyStepBytes   = 2LL * 1024 * 1024;
static const NSUInteger kMaxSubtitles     = 4;
static const NSInteger kMaxSegmentRetries = 3;

// Descripción de tarea de segmento: "hls|<itemID>|<índice>"
static BOOL NVDLParseHLSTask(NSString *desc, NSString **itemID, NSUInteger *idx) {
    if (![desc hasPrefix:kHLSTaskPrefix]) return NO;
    NSString *rest = [desc substringFromIndex:kHLSTaskPrefix.length];
    NSRange bar = [rest rangeOfString:@"|" options:NSBackwardsSearch];
    if (bar.location == NSNotFound) return NO;
    if (itemID) *itemID = [rest substringToIndex:bar.location];
    if (idx) *idx = (NSUInteger)[[rest substringFromIndex:bar.location + 1] integerValue];
    return YES;
}

#pragma mark - Sonda de URL (privada)

@interface NVDLProbe : NSObject <NSURLSessionDataDelegate>
- (void)startWithURL:(NSURL *)url completion:(void (^)(NSHTTPURLResponse *resp, NSError *err))done;
@end

@implementation NVDLProbe {
    void (^_done)(NSHTTPURLResponse *, NSError *);
    NSURLSession *_session;
    BOOL _finished;
}

- (void)startWithURL:(NSURL *)url completion:(void (^)(NSHTTPURLResponse *, NSError *))done {
    _done = [done copy];
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = 20;
    _session = [NSURLSession sessionWithConfiguration:cfg
                                             delegate:self
                                        delegateQueue:[NSOperationQueue mainQueue]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    [req setValue:@"bytes=0-0" forHTTPHeaderField:@"Range"];
    [[_session dataTaskWithRequest:req] resume];
}

- (void)finishWithResponse:(NSHTTPURLResponse *)resp error:(NSError *)err {
    if (_finished) return;
    _finished = YES;
    void (^cb)(NSHTTPURLResponse *, NSError *) = _done;
    _done = nil;
    [_session invalidateAndCancel];
    _session = nil;
    if (cb) cb(resp, err);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask
didReceiveResponse:(NSURLResponse *)response
 completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    completionHandler(NSURLSessionResponseCancel);   // no descargamos el cuerpo
    NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]]
        ? (NSHTTPURLResponse *)response : nil;
    [self finishWithResponse:http error:nil];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
didCompleteWithError:(NSError *)error {
    NSError *e = error ?: [NSError errorWithDomain:@"NVDownloads" code:2
                                          userInfo:@{NSLocalizedDescriptionKey: @"No se obtuvo respuesta del servidor."}];
    [self finishWithResponse:nil error:e];   // si ya terminó por la cabecera, se ignora
}

@end

#pragma mark - Manager

@interface NVDownloadManager ()
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSMutableArray *records;            // NSMutableDictionary, más recientes primero
@property (nonatomic, strong) NSMutableDictionary *tasks;         // itemID -> NSURLSessionDownloadTask
@property (nonatomic, strong) NSMutableDictionary *lastNotified;  // itemID -> bytes en la última notificación
@property (nonatomic, strong) NSURL *directoryURL;
@property (nonatomic, copy) void (^backgroundCompletion)(void);

- (NSURL *)indexURL;
- (void)loadIndex;
- (void)saveIndex;
- (void)postChanged;
- (NSError *)errorWithText:(NSString *)text;
- (NSMutableDictionary *)recordForID:(NSString *)itemID;
- (NSString *)safeName:(NSString *)s;
- (NSString *)headerValue:(NSString *)name inResponse:(NSHTTPURLResponse *)resp;
- (NSMutableDictionary *)baseRecordForItemID:(NSString *)itemID
                                       title:(NSString *)title
                                         url:(NSString *)url
                                         ext:(NSString *)ext
                                        meta:(NSDictionary *)meta
                                      season:(NSNumber *)season
                                     episode:(NSNumber *)episode;
- (void)createHLSRecordWithPlan:(NSDictionary *)plan record:(NSMutableDictionary *)r;
- (void)hlsEnqueueNext:(NSMutableDictionary *)r;
- (void)hlsResume:(NSMutableDictionary *)r;
- (void)hlsFail:(NSMutableDictionary *)r reason:(NSString *)reason;
- (void)hlsSegmentFinished:(NSURLSessionDownloadTask *)task location:(NSURL *)location;
- (void)hlsSegmentFailed:(NSMutableDictionary *)r httpCode:(NSInteger)code error:(NSError *)err;
@end

@implementation NVDownloadManager

+ (instancetype)shared {
    static NVDownloadManager *m;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ m = [[NVDownloadManager alloc] init]; });
    return m;
}

- (instancetype)init {
    if ((self = [super init])) {
        NSURL *support = [[[NSFileManager defaultManager]
                           URLsForDirectory:NSApplicationSupportDirectory
                                  inDomains:NSUserDomainMask] firstObject];
        _directoryURL = [support URLByAppendingPathComponent:@"NVDownloads" isDirectory:YES];
        [[NSFileManager defaultManager] createDirectoryAtURL:_directoryURL
                                 withIntermediateDirectories:YES
                                                  attributes:nil
                                                       error:NULL];
        [_directoryURL setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:NULL];

        _records = [NSMutableArray array];
        _tasks = [NSMutableDictionary dictionary];
        _lastNotified = [NSMutableDictionary dictionary];
        [self loadIndex];

        NSURLSessionConfiguration *cfg =
            [NSURLSessionConfiguration backgroundSessionConfigurationWithIdentifier:kSessionIdentifier];
        cfg.timeoutIntervalForRequest = 60;
        _session = [NSURLSession sessionWithConfiguration:cfg
                                                 delegate:self
                                            delegateQueue:[NSOperationQueue mainQueue]];

        // Reconecta tareas vivas tras relanzar la app y reanuda los HLS sin tarea
        [_session getTasksWithCompletionHandler:^(NSArray *dataTasks, NSArray *uploadTasks,
                                                  NSArray *downloadTasks) {
            dispatch_async(dispatch_get_main_queue(), ^{
                for (NSURLSessionDownloadTask *t in downloadTasks) {
                    NSString *iid = nil;
                    if (NVDLParseHLSTask(t.taskDescription, &iid, NULL)) {
                        self.tasks[iid] = t;
                    } else if (t.taskDescription.length) {
                        self.tasks[t.taskDescription] = t;
                    }
                }
                NSArray *snapshot = [self.records copy];
                for (NSMutableDictionary *r in snapshot) {
                    if (![r[@"state"] isEqualToString:kStateDownloading]) continue;
                    if (self.tasks[r[@"itemID"]]) continue;
                    if ([r[@"kind"] isEqualToString:@"hls"]) {
                        NSLog(@"[NVDL] reanudando HLS itemID=%@ desde segmento %@", r[@"itemID"], r[@"segDone"]);
                        [self hlsResume:r];
                    } else {
                        r[@"state"] = kStateFailed;
                    }
                }
                [self saveIndex];
                [self postChanged];
            });
        }];
    }
    return self;
}

#pragma mark - Persistencia

- (NSURL *)indexURL {
    return [self.directoryURL URLByAppendingPathComponent:kIndexFileName];
}

- (void)loadIndex {
    NSData *d = [NSData dataWithContentsOfURL:[self indexURL]];
    id arr = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
    if (![arr isKindOfClass:[NSArray class]]) return;
    for (id r in arr) {
        if ([r isKindOfClass:[NSDictionary class]]) [self.records addObject:[r mutableCopy]];
    }
}

- (void)saveIndex {
    NSData *d = [NSJSONSerialization dataWithJSONObject:self.records options:0 error:NULL];
    if (d) [d writeToURL:[self indexURL] atomically:YES];
}

- (void)postChanged {
    [[NSNotificationCenter defaultCenter] postNotificationName:NVDownloadsChangedNotification
                                                        object:nil];
}

#pragma mark - Helpers privados

- (NSError *)errorWithText:(NSString *)text {
    return [NSError errorWithDomain:@"NVDownloads" code:1
                           userInfo:@{NSLocalizedDescriptionKey: text}];
}

- (NSMutableDictionary *)recordForID:(NSString *)itemID {
    if (itemID.length == 0) return nil;
    for (NSMutableDictionary *r in self.records) {
        if ([r[@"itemID"] isEqualToString:itemID]) return r;
    }
    return nil;
}

- (NSString *)safeName:(NSString *)s {
    NSCharacterSet *bad = [[NSCharacterSet alphanumericCharacterSet] invertedSet];
    return [[s componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@"_"];
}

- (NSString *)headerValue:(NSString *)name inResponse:(NSHTTPURLResponse *)resp {
    for (NSString *k in resp.allHeaderFields) {
        if ([k caseInsensitiveCompare:name] == NSOrderedSame) {
            id v = resp.allHeaderFields[k];
            return [v isKindOfClass:[NSString class]] ? v : nil;
        }
    }
    return nil;
}

- (NSMutableDictionary *)baseRecordForItemID:(NSString *)itemID
                                       title:(NSString *)title
                                         url:(NSString *)url
                                         ext:(NSString *)ext
                                        meta:(NSDictionary *)meta
                                      season:(NSNumber *)season
                                     episode:(NSNumber *)episode {
    NSMutableDictionary *r = [NSMutableDictionary dictionary];
    r[@"itemID"] = itemID;
    r[@"title"] = title.length ? title : itemID;
    r[@"url"] = url;
    r[@"ext"] = ext;
    r[@"state"] = kStateDownloading;
    r[@"received"] = @(0);
    r[@"total"] = @(0);
    r[@"addedAt"] = @([[NSDate date] timeIntervalSince1970]);
    if (meta[@"id"]) r[@"metaID"] = meta[@"id"];
    if (meta[@"type"]) r[@"type"] = meta[@"type"];
    if (meta[@"name"]) r[@"name"] = meta[@"name"];
    if (meta[@"poster"]) r[@"poster"] = meta[@"poster"];
    if (season) r[@"season"] = season;
    if (episode) r[@"episode"] = episode;
    return r;
}

#pragma mark - API pública

- (void)probeURL:(NSString *)url completion:(void (^)(NSError *, NSString *))done {
    NSURL *u = [NSURL URLWithString:url];
    NSString *scheme = u.scheme.lowercaseString;
    if (!u || !([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"])) {
        done([self errorWithText:@"La URL no es http(s)."], nil);
        return;
    }

    NVDLProbe *probe = [[NVDLProbe alloc] init];
    [probe startWithURL:u completion:^(NSHTTPURLResponse *resp, NSError *err) {
        if (err || !resp) {
            done(err ?: [self errorWithText:@"No se pudo consultar la URL."], nil);
            return;
        }
        NSLog(@"[NVDL] sonda http=%ld type=%@ final=%@",
              (long)resp.statusCode,
              [self headerValue:@"Content-Type" inResponse:resp] ?: @"(sin tipo)",
              resp.URL.absoluteString ?: @"");

        if (resp.statusCode < 200 || resp.statusCode > 299) {
            done([self errorWithText:[NSString stringWithFormat:@"El servidor respondió HTTP %ld. La URL puede haber caducado.", (long)resp.statusCode]], nil);
            return;
        }

        NSString *mime = [[[self headerValue:@"Content-Type" inResponse:resp] ?: @"" lowercaseString]
                          componentsSeparatedByString:@";"].firstObject;
        mime = [mime stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSString *pathExt = resp.URL.path.pathExtension.lowercaseString ?: @"";

        if ([mime isEqualToString:@"video/mp4"]) { done(nil, @"mp4"); return; }
        if ([mime isEqualToString:@"video/x-m4v"]) { done(nil, @"m4v"); return; }
        if ([mime isEqualToString:@"video/quicktime"]) { done(nil, @"mov"); return; }
        if ([mime isEqualToString:@"video/x-matroska"] || [mime isEqualToString:@"application/x-matroska"]) {
            done(nil, @"mkv");
            return;
        }
        if ([mime isEqualToString:@"application/vnd.apple.mpegurl"] ||
            [mime isEqualToString:@"application/x-mpegurl"]) {
            done(nil, @"m3u8");
            return;
        }

        // Algunos servidores devuelven octet-stream: solo se acepta si la extensión final es válida
        NSArray *generic = @[@"application/octet-stream", @"binary/octet-stream", @"application/download", @""];
        if ([generic containsObject:mime] && [@[@"mp4", @"m4v", @"mov", @"mkv", @"m3u8"] containsObject:pathExt]) {
            done(nil, pathExt);
            return;
        }

        if ([mime isEqualToString:@"application/dash+xml"]) {
            done([self errorWithText:@"Es un stream DASH (.mpd). No se puede descargar."], nil);
        } else if ([mime isEqualToString:@"text/html"]) {
            done([self errorWithText:@"La URL devuelve una página web (puede ser login o error), no un vídeo."], nil);
        } else {
            done([self errorWithText:[NSString stringWithFormat:@"Tipo no soportado: %@", mime.length ? mime : @"desconocido"]], nil);
        }
    }];
}

- (void)startDownloadWithURL:(NSString *)url
                         ext:(NSString *)ext
                      itemID:(NSString *)itemID
                       title:(NSString *)title
                        meta:(NSDictionary *)meta
                      season:(NSNumber *)season
                     episode:(NSNumber *)episode
                  completion:(void (^)(NSError *))done {
    if (ext.length == 0) { done([self errorWithText:@"Falta el tipo de archivo."]); return; }
    if (itemID.length == 0) { done([self errorWithText:@"Falta el identificador del contenido."]); return; }

    NSMutableDictionary *existing = [self recordForID:itemID];
    if (existing && ![existing[@"state"] isEqualToString:kStateFailed]) {
        done([self errorWithText:@"Ese contenido ya está descargado o en curso."]);
        return;
    }

    // Reanudar un HLS fallido: se conservan los segmentos ya escritos
    if (existing && [existing[@"kind"] isEqualToString:@"hls"] && [ext isEqualToString:@"m3u8"]) {
        [NVHLSResolver resolveURL:url completion:^(NSError *err, NSDictionary *plan) {
            if (err) { done(err); return; }
            NSMutableDictionary *rec = [self recordForID:itemID];
            if (!rec) { done([self errorWithText:@"La descarga ya no existe."]); return; }

            NSArray *segs = plan[@"segments"];
            if (segs.count != [rec[@"segments"] count]) {
                // Otra versión del vídeo: no se puede reanudar, se empieza de cero
                [self removeItemID:itemID];
                NSMutableDictionary *fresh = [self baseRecordForItemID:itemID title:title url:url
                                                                    ext:@"ts" meta:meta
                                                                 season:season episode:episode];
                [self createHLSRecordWithPlan:plan record:fresh];
                done(nil);
                return;
            }
            rec[@"segments"] = segs;
            rec[@"url"] = url;
            rec[@"state"] = kStateDownloading;
            rec[@"retries"] = @(0);
            rec[@"total"] = plan[@"bytes"] ?: @(0);
            [self saveIndex];
            [self postChanged];
            [self hlsResume:rec];
            done(nil);
        }];
        return;
    }

    if (existing) [self removeItemID:itemID];

    NSDictionary *fs = [[NSFileManager defaultManager] attributesOfFileSystemForPath:NSHomeDirectory()
                                                                               error:NULL];
    NSNumber *freeBytes = fs[NSFileSystemFreeSize];
    if (freeBytes && freeBytes.longLongValue < kMinFreeBytes) {
        done([self errorWithText:@"Poco espacio libre en el iPad (menos de 300 MB)."]);
        return;
    }

    if ([ext isEqualToString:@"m3u8"]) {
        [NVHLSResolver resolveURL:url completion:^(NSError *err, NSDictionary *plan) {
            if (err) { done(err); return; }
            NSMutableDictionary *r = [self baseRecordForItemID:itemID title:title url:url
                                                          ext:@"ts" meta:meta
                                                       season:season episode:episode];
            [self createHLSRecordWithPlan:plan record:r];
            done(nil);
        }];
        return;
    }

    // Archivo entero (mp4, m4v, mov, mkv)
    NSURL *u = [NSURL URLWithString:url];
    if (!u) { done([self errorWithText:@"URL no válida."]); return; }

    NSMutableDictionary *r = [self baseRecordForItemID:itemID title:title url:url
                                                  ext:ext meta:meta
                                               season:season episode:episode];
    r[@"kind"] = @"file";
    [self.records insertObject:r atIndex:0];

    NSURLSessionDownloadTask *task = [self.session downloadTaskWithURL:u];
    task.taskDescription = itemID;
    self.tasks[itemID] = task;
    [task resume];

    [self saveIndex];
    [self postChanged];
    NSLog(@"[NVDL] inicio itemID=%@ ext=%@", itemID, ext);
    done(nil);
}

- (NSArray *)items {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *r in self.records) [out addObject:[r copy]];
    return out;
}

- (NSDictionary *)itemForID:(NSString *)itemID {
    return [[self recordForID:itemID] copy];
}

- (NSURL *)playableFileURLForID:(NSString *)itemID {
    NSDictionary *r = [self recordForID:itemID];
    if (![r[@"state"] isEqualToString:kStateCompleted] || !r[@"file"]) return nil;
    NSURL *u = [self.directoryURL URLByAppendingPathComponent:r[@"file"]];
    return [[NSFileManager defaultManager] fileExistsAtPath:u.path] ? u : nil;
}

- (void)removeItemID:(NSString *)itemID {
    if (itemID.length == 0) return;
    NSURLSessionDownloadTask *t = self.tasks[itemID];
    [t cancel];
    [self.tasks removeObjectForKey:itemID];
    [self.lastNotified removeObjectForKey:itemID];

    NSMutableDictionary *r = [self recordForID:itemID];
    if (r) {
        if (r[@"file"]) {
            NSURL *u = [self.directoryURL URLByAppendingPathComponent:r[@"file"]];
            [[NSFileManager defaultManager] removeItemAtURL:u error:NULL];
        }
        for (NSDictionary *s in r[@"subs"]) {
            NSURL *su = [self.directoryURL URLByAppendingPathComponent:s[@"file"]];
            [[NSFileManager defaultManager] removeItemAtURL:su error:NULL];
        }
        [self.records removeObjectIdenticalTo:r];
    }
    [self saveIndex];
    [self postChanged];
}

- (void)handleEventsForBackgroundSession:(void (^)(void))completionHandler {
    self.backgroundCompletion = completionHandler;
}

#pragma mark - HLS por segmentos

- (void)createHLSRecordWithPlan:(NSDictionary *)plan record:(NSMutableDictionary *)r {
    r[@"kind"] = @"hls";
    r[@"file"] = [NSString stringWithFormat:@"%@.ts", [self safeName:r[@"itemID"]]];
    r[@"segments"] = plan[@"segments"];
    r[@"segDone"] = @(0);
    r[@"retries"] = @(0);
    r[@"total"] = plan[@"bytes"] ?: @(0);
    r[@"subsHLS"] = plan[@"subs"] ?: @[];

    NSURL *file = [self.directoryURL URLByAppendingPathComponent:r[@"file"]];
    [[NSFileManager defaultManager] createFileAtPath:file.path contents:nil attributes:nil];

    [self.records insertObject:r atIndex:0];
    NSLog(@"[NVDL] HLS inicio itemID=%@ segmentos=%lu",
          r[@"itemID"], (unsigned long)[plan[@"segments"] count]);
    [self saveIndex];
    [self postChanged];
    [self hlsEnqueueNext:r];
}

// Encola el segmento segDone, o marca la descarga como completa si ya no quedan
- (void)hlsEnqueueNext:(NSMutableDictionary *)r {
    NSString *itemID = r[@"itemID"];
    NSArray *segs = r[@"segments"];
    NSUInteger idx = [r[@"segDone"] unsignedIntegerValue];

    if (idx >= segs.count) {
        r[@"state"] = kStateCompleted;
        [self.tasks removeObjectForKey:itemID];
        [self saveIndex];
        [self postChanged];
        NSLog(@"[NVDL] HLS completada itemID=%@ segmentos=%lu", itemID, (unsigned long)segs.count);
        return;
    }

    NSURL *u = [NSURL URLWithString:segs[idx]];
    if (!u) { [self hlsFail:r reason:@"URL de segmento no válida"]; return; }

    NSURLSessionDownloadTask *task = [self.session downloadTaskWithURL:u];
    task.taskDescription = [NSString stringWithFormat:@"%@%@|%lu", kHLSTaskPrefix, itemID, (unsigned long)idx];
    self.tasks[itemID] = task;
    [task resume];
}

// Reabre el archivo, descarta bytes de un segmento que no llegó a guardarse en el índice y continúa
- (void)hlsResume:(NSMutableDictionary *)r {
    if (!r[@"file"]) { [self hlsFail:r reason:@"Falta el nombre del archivo."]; return; }
    NSURL *file = [self.directoryURL URLByAppendingPathComponent:r[@"file"]];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:file.path];
    if (!fh) { [self hlsFail:r reason:@"Falta el archivo parcial."]; return; }
    @try {
        [fh truncateFileAtOffset:[r[@"received"] unsignedLongLongValue]];
    } @catch (NSException *e) {
        [fh closeFile];
        [self hlsFail:r reason:@"No se pudo preparar el archivo parcial."];
        return;
    }
    [fh closeFile];
    [self hlsEnqueueNext:r];
}

- (void)hlsFail:(NSMutableDictionary *)r reason:(NSString *)reason {
    NSLog(@"[NVDL] HLS fallida itemID=%@ %@", r[@"itemID"], reason);
    [self.tasks removeObjectForKey:r[@"itemID"]];
    r[@"state"] = kStateFailed;
    r[@"error"] = reason;
    [self saveIndex];
    [self postChanged];
}

- (void)hlsSegmentFinished:(NSURLSessionDownloadTask *)task location:(NSURL *)location {
    NSString *itemID = nil;
    NSUInteger idx = 0;
    if (!NVDLParseHLSTask(task.taskDescription, &itemID, &idx)) return;

    NSMutableDictionary *r = [self recordForID:itemID];
    if (!r || ![r[@"state"] isEqualToString:kStateDownloading]) return;
    if (idx != [r[@"segDone"] unsignedIntegerValue]) return;   // no es el esperado

    NSInteger code = [task.response isKindOfClass:[NSHTTPURLResponse class]]
        ? [(NSHTTPURLResponse *)task.response statusCode] : 0;
    if (code < 200 || code > 299) {
        [self hlsSegmentFailed:r httpCode:code error:nil];
        return;
    }

    // Hay que escribir aquí: iOS borra el archivo temporal al salir del delegado
    NSData *data = [NSData dataWithContentsOfURL:location];
    NSURL *file = [self.directoryURL URLByAppendingPathComponent:r[@"file"]];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:file.path];
    if (!data || !fh) {
        [fh closeFile];
        [self hlsFail:r reason:@"No se pudo escribir el segmento en disco."];
        return;
    }
    @try {
        [fh seekToEndOfFile];
        [fh writeData:data];
    } @catch (NSException *e) {
        [fh closeFile];
        [self hlsFail:r reason:[@"Escritura fallida: " stringByAppendingString:e.reason ?: @""]];
        return;
    }
    [fh closeFile];

    r[@"segDone"] = @(idx + 1);
    r[@"received"] = @([r[@"received"] unsignedLongLongValue] + data.length);
    r[@"retries"] = @(0);
    [self.tasks removeObjectForKey:itemID];
    [self saveIndex];
    [self postChanged];
    [self hlsEnqueueNext:r];
}

- (void)hlsSegmentFailed:(NSMutableDictionary *)r httpCode:(NSInteger)code error:(NSError *)err {
    NSString *itemID = r[@"itemID"];
    [self.tasks removeObjectForKey:itemID];

    if (code == 401 || code == 403) {
        [self hlsFail:r reason:@"El enlace del vídeo caducó. Vuelve a pulsar Descargar en la lista de streams para reanudar."];
        return;
    }

    NSInteger retries = [r[@"retries"] integerValue];
    if (retries >= kMaxSegmentRetries) {
        [self hlsFail:r reason:[NSString stringWithFormat:@"Segmento %@ fallido (HTTP %ld, %@)",
                                r[@"segDone"], (long)code, err.localizedDescription ?: @"sin detalle"]];
        return;
    }

    r[@"retries"] = @(retries + 1);
    [self saveIndex];
    NSLog(@"[NVDL] reintento %ld itemID=%@ segmento=%@ http=%ld",
          (long)(retries + 1), itemID, r[@"segDone"], (long)code);
    [self hlsEnqueueNext:r];   // reintento inmediato del mismo segmento
}

#pragma mark - NSURLSessionDownloadDelegate

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)downloadTask
      didWriteData:(int64_t)bytesWritten
 totalBytesWritten:(int64_t)totalBytesWritten
totalBytesExpectedToWrite:(int64_t)totalBytesExpectedToWrite {
    NSString *itemID = downloadTask.taskDescription;
    NSMutableDictionary *r = [self recordForID:itemID];
    if (!r) return;   // también ignora los segmentos HLS, cuyo descriptor no es un itemID

    r[@"received"] = @(totalBytesWritten);
    r[@"total"] = @(totalBytesExpectedToWrite);

    NSNumber *last = self.lastNotified[itemID];
    if (!last || (totalBytesWritten - last.longLongValue) >= kNotifyStepBytes) {
        self.lastNotified[itemID] = @(totalBytesWritten);
        [self postChanged];
    }
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)downloadTask
didFinishDownloadingToURL:(NSURL *)location {
    if (NVDLParseHLSTask(downloadTask.taskDescription, NULL, NULL)) {
        [self hlsSegmentFinished:downloadTask location:location];
        return;
    }

    NSString *itemID = downloadTask.taskDescription;
    if (itemID.length == 0) return;
    [self.tasks removeObjectForKey:itemID];
    [self.lastNotified removeObjectForKey:itemID];

    NSMutableDictionary *r = [self recordForID:itemID];
    if (!r) return;   // cancelada desde removeItemID

    NSInteger code = [downloadTask.response isKindOfClass:[NSHTTPURLResponse class]]
        ? [(NSHTTPURLResponse *)downloadTask.response statusCode] : 0;
    if (code < 200 || code > 299) {
        NSLog(@"[NVDL] HTTP %ld itemID=%@", (long)code, itemID);
        r[@"state"] = kStateFailed;
        [self saveIndex];
        [self postChanged];
        return;
    }

    // Hay que mover el archivo temporal aquí mismo: iOS lo borra al volver del delegate
    NSString *ext = r[@"ext"] ?: @"mp4";
    NSString *fileName = [NSString stringWithFormat:@"%@.%@", [self safeName:itemID], ext];
    NSURL *dest = [self.directoryURL URLByAppendingPathComponent:fileName];
    [[NSFileManager defaultManager] removeItemAtURL:dest error:NULL];

    NSError *mv = nil;
    if (![[NSFileManager defaultManager] moveItemAtURL:location toURL:dest error:&mv]) {
        NSLog(@"[NVDL] no se pudo mover itemID=%@ %@", itemID, mv.localizedDescription);
        r[@"state"] = kStateFailed;
    } else {
        r[@"file"] = fileName;
        r[@"state"] = kStateCompleted;
        NSLog(@"[NVDL] completada itemID=%@", itemID);
    }
    [self saveIndex];
    [self postChanged];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
didCompleteWithError:(NSError *)error {
    NSString *desc = task.taskDescription;

    NSString *hlsItem = nil;
    NSUInteger idx = 0;
    if (NVDLParseHLSTask(desc, &hlsItem, &idx)) {
        if (!error) return;                          // éxito: lo gestiona didFinishDownloadingToURL
        if (error.code == NSURLErrorCancelled) return;
        NSMutableDictionary *r = [self recordForID:hlsItem];
        if (!r || ![r[@"state"] isEqualToString:kStateDownloading]) return;
        if (idx != [r[@"segDone"] unsignedIntegerValue]) return;
        NSLog(@"[NVDL] error de red itemID=%@ %@", hlsItem, error.localizedDescription);
        [self hlsSegmentFailed:r httpCode:0 error:error];
        return;
    }

    if (desc.length == 0 || !error) return;          // éxito: ya gestionado en didFinishDownloading
    [self.tasks removeObjectForKey:desc];

    NSMutableDictionary *r = [self recordForID:desc];
    if (!r || [r[@"state"] isEqualToString:kStateCompleted]) return;

    NSLog(@"[NVDL] error itemID=%@ %@", desc, error.localizedDescription);
    r[@"state"] = kStateFailed;
    [self saveIndex];
    [self postChanged];
}

- (void)URLSessionDidFinishEventsForBackgroundURLSession:(NSURLSession *)session {
    void (^cb)(void) = self.backgroundCompletion;
    self.backgroundCompletion = nil;
    if (cb) cb();
}

#pragma mark - Subtítulos

- (void)addSubtitles:(NSArray *)subs forItemID:(NSString *)itemID {
    if (itemID.length == 0 || [self recordForID:itemID] == nil || subs.count == 0) return;

    for (NSUInteger i = 0; i < subs.count && i < kMaxSubtitles; i++) {
        NSDictionary *s = subs[i];
        NSString *fileName = [NSString stringWithFormat:@"%@_sub%lu.%@",
                              [self safeName:itemID], (unsigned long)i, s[@"fmt"]];

        [NVSubtitles downloadURL:s[@"url"] completion:^(NSData *data, NSString *path, NSError *err) {
            if (path) [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
            if (!data) {
                NSLog(@"[NVDL] subtítulo fallido itemID=%@ %@", itemID, err.localizedDescription);
                return;
            }
            NSMutableDictionary *r = [self recordForID:itemID];
            if (!r) return;

            NSURL *dest = [self.directoryURL URLByAppendingPathComponent:fileName];
            if (![data writeToURL:dest atomically:YES]) return;

            NSMutableArray *list = [(r[@"subs"] ?: @[]) mutableCopy];
            [list addObject:@{
                @"file": fileName,
                @"lang": s[@"lang"] ?: @"?",
                @"langName": s[@"langName"] ?: @"",
                @"addon": s[@"addon"] ?: @"",
                @"fmt": s[@"fmt"] ?: @"srt"
            }];
            r[@"subs"] = list;
            [self saveIndex];
            [self postChanged];
            NSLog(@"[NVDL] subtítulo guardado itemID=%@ %@", itemID, fileName);
        }];
    }
}

- (NSArray *)localSubtitlesForID:(NSString *)itemID {
    NSDictionary *r = [self recordForID:itemID];
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *s in r[@"subs"]) {
        NSString *path = [[self.directoryURL URLByAppendingPathComponent:s[@"file"]] path];
        if (![[NSFileManager defaultManager] fileExistsAtPath:path]) continue;
        [out addObject:@{
            @"path": path,
            @"lang": s[@"lang"] ?: @"",
            @"langName": s[@"langName"] ?: @"",
            @"addon": s[@"addon"] ?: @"",
            @"fmt": s[@"fmt"] ?: @"srt"
        }];
    }
    return out;
}

@end
