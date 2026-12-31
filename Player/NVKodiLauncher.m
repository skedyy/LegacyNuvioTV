// NVKodiLauncher.m
#import "NVKodiLauncher.h"
#import <UIKit/UIKit.h>
#import "NVHistoryStore.h"

static NSString *const kKodiRPC = @"http://127.0.0.1:8080/jsonrpc";
static const NSTimeInterval kKodiWaitTimeout = 30.0;
static const NSTimeInterval kKodiPlayerTimeout = 15.0;

static NSError *NVKodiErr(NSString *text) {
    return [NSError errorWithDomain:@"NVKodi" code:1 userInfo:@{NSLocalizedDescriptionKey: text}];
}

@implementation NVKodiLauncher

+ (BOOL)isKodiInstalled {
    return [[UIApplication sharedApplication] canOpenURL:[NSURL URLWithString:@"kodi://"]];
}

+ (void)rpc:(NSString *)method
     params:(NSDictionary *)params
    timeout:(NSTimeInterval)timeout
 completion:(void (^)(NSDictionary *json, NSError *error))done {
    NSMutableDictionary *body = [@{@"jsonrpc": @"2.0", @"method": method, @"id": @1} mutableCopy];
    if (params) body[@"params"] = params;

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:kKodiRPC]];
    req.HTTPMethod = @"POST";
    req.timeoutInterval = timeout;
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:NULL];
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];

    [[[NSURLSession sharedSession] dataTaskWithRequest:req
        completionHandler:^(NSData *d, NSURLResponse *resp, NSError *err) {
        NSDictionary *json = nil;
        if (!err && d) {
            id j = [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL];
            if ([j isKindOfClass:[NSDictionary class]]) json = j;
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(json, err); });
    }] resume];
}

+ (void)waitForKodi:(NSDate *)deadline next:(void (^)(NSError *error))next {
    [self rpc:@"JSONRPC.Ping" params:nil timeout:2.0
   completion:^(NSDictionary *json, NSError *err) {
        if ([json[@"result"] isEqualToString:@"pong"]) {
            next(nil);
            return;
        }
        if ([[NSDate date] compare:deadline] == NSOrderedDescending) {
            next(NVKodiErr(@"Kodi no responde en 127.0.0.1:8080. Revisa que el control HTTP esté activado en Ajustes → Servicios → Control."));
            return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [self waitForKodi:deadline next:next];
        });
    }];
}

// Espera a que Kodi tenga un reproductor de vídeo activo (playerid 1). Devuelve el id o -1.
+ (void)waitForPlayer:(NSDate *)deadline next:(void (^)(NSInteger playerId))next {
    [self rpc:@"Player.GetActivePlayers" params:nil timeout:2.0
   completion:^(NSDictionary *json, NSError *err) {
        NSArray *players = [json[@"result"] isKindOfClass:[NSArray class]] ? json[@"result"] : nil;
        for (NSDictionary *p in players) {
            if ([p[@"type"] isEqualToString:@"video"]) {
                next([p[@"playerid"] integerValue]);
                return;
            }
        }
        if ([[NSDate date] compare:deadline] == NSOrderedDescending) {
            next(-1);
            return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [self waitForPlayer:deadline next:next];
        });
    }];
}

+ (void)playLocalFile:(NSString *)path completion:(void (^)(NSError *))done {
    [self playLocalFile:path startSeconds:0 completion:done];
}

+ (void)playLocalFile:(NSString *)path
         startSeconds:(double)startSeconds
           completion:(void (^)(NSError *))done {
    if (![self isKodiInstalled]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (done) done(NVKodiErr(@"Kodi no está instalado en este iPad."));
        });
        return;
    }

    UIApplication *app = [UIApplication sharedApplication];
    __block UIBackgroundTaskIdentifier task = UIBackgroundTaskInvalid;

    void (^finish)(NSError *) = ^(NSError *err) {
        if (task != UIBackgroundTaskInvalid) {
            [app endBackgroundTask:task];
            task = UIBackgroundTaskInvalid;
        }
        if (done) done(err);
    };

    task = [app beginBackgroundTaskWithExpirationHandler:^{
        if (task != UIBackgroundTaskInvalid) {
            [app endBackgroundTask:task];
            task = UIBackgroundTaskInvalid;
        }
    }];

    NSLog(@"[NVKodi] abriendo kodi://");
    [app openURL:[NSURL URLWithString:@"kodi://"]];

    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:kKodiWaitTimeout];
    [self waitForKodi:deadline next:^(NSError *waitErr) {
        if (waitErr) {
            NSLog(@"[NVKodi] %@", waitErr.localizedDescription);
            finish(waitErr);
            return;
        }
        NSLog(@"[NVKodi] servidor listo, enviando Player.Open");
        [self rpc:@"Player.Open" params:@{@"item": @{@"file": path}} timeout:10.0
       completion:^(NSDictionary *json, NSError *err) {
            if (![json[@"result"] isEqualToString:@"OK"]) {
                NSLog(@"[NVKodi] Player.Open falló json=%@ err=%@", json, err.localizedDescription);
                finish(err ?: NVKodiErr([NSString stringWithFormat:@"Kodi respondió: %@", json]));
                return;
            }
            NSLog(@"[NVKodi] Player.Open OK");

            if (startSeconds <= 0) {
                finish(nil);
                return;
            }

            // Espera a que el reproductor esté activo y salta a la posición guardada
            NSDate *playerDeadline = [NSDate dateWithTimeIntervalSinceNow:kKodiPlayerTimeout];
            [self waitForPlayer:playerDeadline next:^(NSInteger playerId) {
                if (playerId < 0) {
                    NSLog(@"[NVKodi] no apareció reproductor, se reproduce desde el inicio");
                    finish(nil);
                    return;
                }
                NSLog(@"[NVKodi] seek a %.0f s (playerid=%ld)", startSeconds, (long)playerId);
                [self rpc:@"Player.Seek"
                   params:@{@"playerid": @(playerId), @"value": @{@"seconds": @((NSInteger)startSeconds)}}
                  timeout:5.0
               completion:^(NSDictionary *json2, NSError *err2) {
                    if (![json2[@"result"] isKindOfClass:[NSDictionary class]] && !json2[@"result"]) {
                        NSLog(@"[NVKodi] Player.Seek falló json=%@", json2);
                    }
                    finish(nil);
                }];
            }];
        }];
    }];
}

#pragma mark - Progreso de Kodi

static NSString *const kKodiSessionKey = @"nv.kodi.session";
static BOOL sKodiObserving = NO;

+ (void)beginTrackingItemID:(NSString *)itemID {
    if (itemID.length == 0) return;
    [[NSUserDefaults standardUserDefaults] setObject:itemID forKey:kKodiSessionKey];
    if (!sKodiObserving) {
        sKodiObserving = YES;
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(kodiAppBecameActive)
                                                     name:UIApplicationDidBecomeActiveNotification
                                                   object:nil];
    }
}

+ (double)secondsFromKodiTime:(id)t {
    if (![t isKindOfClass:[NSDictionary class]]) return -1;
    NSDictionary *d = t;
    return [d[@"hours"] doubleValue] * 3600.0
         + [d[@"minutes"] doubleValue] * 60.0
         + [d[@"seconds"] doubleValue]
         + [d[@"milliseconds"] doubleValue] / 1000.0;
}

+ (void)kodiAppBecameActive {
    NSString *itemID = [[NSUserDefaults standardUserDefaults] stringForKey:kKodiSessionKey];
    if (itemID.length == 0) return;

    [self rpc:@"Player.GetActivePlayers" params:nil timeout:3.0
   completion:^(NSDictionary *json, NSError *err) {
        if (err) {
            NSLog(@"[NVKodi] progreso: Kodi no responde, se conserva la última posición");
            return;
        }
        NSDictionary *video = nil;
        id players = json[@"result"];
        if ([players isKindOfClass:[NSArray class]]) {
            for (NSDictionary *p in players) {
                if ([p[@"type"] isEqualToString:@"video"]) { video = p; break; }
            }
        }
        if (!video) {
            NSLog(@"[NVKodi] progreso: sin reproductor activo, fin de sesión");
            [[NSUserDefaults standardUserDefaults] removeObjectForKey:kKodiSessionKey];
            return;
        }

        NSInteger playerId = [video[@"playerid"] integerValue];
        [self rpc:@"Player.GetProperties"
           params:@{@"playerid": @(playerId), @"properties": @[@"time", @"totaltime"]}
          timeout:3.0
       completion:^(NSDictionary *json2, NSError *err2) {
            NSDictionary *r = [json2[@"result"] isKindOfClass:[NSDictionary class]] ? json2[@"result"] : nil;
            double pos = [self secondsFromKodiTime:r[@"time"]];
            double dur = [self secondsFromKodiTime:r[@"totaltime"]];
            if (pos < 0 || dur <= 0) return;

            [[NVHistoryStore shared] updatePosition:pos duration:dur forItemID:itemID];
            NSLog(@"[NVKodi] progreso guardado %.0f / %.0f s itemID=%@", pos, dur, itemID);
        }];
    }];
}

@end
