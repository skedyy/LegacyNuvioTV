#import "NVAuth.h"
#import <UIKit/UIKit.h>
#import <Security/Security.h>

NSString *const NVAuthStateChangedNotification = @"NVAuthStateChangedNotification";

static NSString *const kAPIBase        = @"https://api.nuvio.tv";
static NSString *const kPublishableKey = @"sb_publishable_1Clq8rlTVACkdcZuqr6_AD__xUUC_EN";
static NSString *const kDeviceLinkBase = @"https://nuvio.tv/link";
static NSString *const kKeychainService = @"com.skedtz.legacynuviotv.auth";
static NSString *const kKeychainAccount = @"session";

#pragma mark - Helpers

static NSDictionary *NVDict(id j) {
    return [j isKindOfClass:[NSDictionary class]] ? j : @{};
}

static NSDictionary *NVFirstRow(id j) {
    if ([j isKindOfClass:[NSArray class]]) return NVDict([j firstObject]);
    return NVDict(j);
}

// Lee fechas ISO8601 de Postgres. Ignora fracciones y zona horaria (el servidor responde en UTC).
static NSTimeInterval NVEpoch(id value) {
    if (![value isKindOfClass:[NSString class]]) return 0;
    NSString *s = value;
    if (s.length < 19) return 0;
    static NSDateFormatter *f = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        f = [[NSDateFormatter alloc] init];
        f.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
        f.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
        f.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss";
    });
    NSDate *d = [f dateFromString:[s substringToIndex:19]];
    return d ? d.timeIntervalSince1970 : 0;
}

static NSTimeInterval NVJWTExp(id token) {
    if (![token isKindOfClass:[NSString class]]) return 0;
    NSArray *parts = [(NSString *)token componentsSeparatedByString:@"."];
    if (parts.count < 2) return 0;
    NSString *b64 = [[parts[1] stringByReplacingOccurrencesOfString:@"-" withString:@"+"]
                     stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    while (b64.length % 4) b64 = [b64 stringByAppendingString:@"="];
    NSData *data = [[NSData alloc] initWithBase64EncodedString:b64 options:0];
    id payload = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    NSNumber *exp = NVDict(payload)[@"exp"];
    return [exp isKindOfClass:[NSNumber class]] ? exp.doubleValue : 0;
}

// expires_at (epoch) > expires_in (segundos) > exp del JWT
static NSTimeInterval NVTokenExpiry(NSDictionary *t) {
    NSNumber *at = t[@"expires_at"];
    if ([at isKindOfClass:[NSNumber class]] && at.doubleValue > 0) return at.doubleValue;
    NSNumber *ein = t[@"expires_in"];
    if ([ein isKindOfClass:[NSNumber class]] && ein.doubleValue > 0) {
        return [[NSDate date] timeIntervalSince1970] + ein.doubleValue;
    }
    return NVJWTExp(t[@"access_token"]);
}

static NSString *NVRandomNonce(void) {
    uint8_t bytes[24];
    if (SecRandomCopyBytes(kSecRandomDefault, sizeof(bytes), bytes) != errSecSuccess) {
        // Si esto falla, el nonce no es seguro: mejor no iniciar sesión
        NSLog(@"[NVAuth] SecRandomCopyBytes falló");
        return nil;
    }
    NSString *b64 = [[NSData dataWithBytes:bytes length:sizeof(bytes)] base64EncodedStringWithOptions:0];
    b64 = [b64 stringByReplacingOccurrencesOfString:@"+" withString:@"-"];
    b64 = [b64 stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    return [b64 stringByReplacingOccurrencesOfString:@"=" withString:@""];
}

#pragma mark - Keychain

static NSDictionary *NVKeychainQuery(void) {
    return @{ (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
              (__bridge id)kSecAttrService: kKeychainService,
              (__bridge id)kSecAttrAccount: kKeychainAccount };
}

static void NVKeychainSave(NSData *data) {
    SecItemDelete((__bridge CFDictionaryRef)NVKeychainQuery());
    NSMutableDictionary *q = [NVKeychainQuery() mutableCopy];
    q[(__bridge id)kSecValueData] = data;
    q[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    OSStatus st = SecItemAdd((__bridge CFDictionaryRef)q, NULL);
    NSLog(@"[NVAuth] keychain save status=%d", (int)st);
}

static NSData *NVKeychainLoad(void) {
    NSMutableDictionary *q = [NVKeychainQuery() mutableCopy];
    q[(__bridge id)kSecReturnData] = (__bridge id)kCFBooleanTrue;
    q[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef out = NULL;
    OSStatus st = SecItemCopyMatching((__bridge CFDictionaryRef)q, &out);
    return st == errSecSuccess ? (__bridge_transfer NSData *)out : nil;
}

static void NVKeychainDelete(void) {
    SecItemDelete((__bridge CFDictionaryRef)NVKeychainQuery());
}

#pragma mark - HTTP

typedef void (^NVResponse)(id json, NSInteger status, NSError *error);

// bearer nil = clave pública (peticiones anónimas). Las respuestas llegan en la cola principal.
static void NVRequest(NSString *method, NSString *path, NSString *bearer, id body, NVResponse done) {
    NSURL *url = [NSURL URLWithString:[kAPIBase stringByAppendingString:path]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = method;
    req.timeoutInterval = 20;
    [req setValue:kPublishableKey forHTTPHeaderField:@"apikey"];
    [req setValue:[@"Bearer " stringByAppendingString:bearer ?: kPublishableKey]
          forHTTPHeaderField:@"Authorization"];
    if (body) {
        req.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:NULL];
        [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    }
    [[[NSURLSession sharedSession] dataTaskWithRequest:req
                                     completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSInteger status = [(NSHTTPURLResponse *)resp statusCode];
        id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        if (!err && status >= 400) {
            NSDictionary *d = NVDict(json);
            NSString *msg = d[@"msg"] ?: d[@"message"] ?: d[@"error_description"] ?: d[@"error"]
                            ?: [NSString stringWithFormat:@"HTTP %ld", (long)status];
            err = [NSError errorWithDomain:@"NVAuth" code:status
                                  userInfo:@{NSLocalizedDescriptionKey: msg}];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(json, status, err); });
    }] resume];
}

#pragma mark - NVAuthSession

@implementation NVAuthSession

- (BOOL)isExpired {
    if (self.expiresAt <= 0) return NO;
    return [[NSDate date] timeIntervalSince1970] >= self.expiresAt - 30;
}

- (NSDictionary *)dictionaryRepresentation {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    if (self.accessToken) d[@"accessToken"] = self.accessToken;
    if (self.refreshToken) d[@"refreshToken"] = self.refreshToken;
    if (self.userId) d[@"userId"] = self.userId;
    if (self.email) d[@"email"] = self.email;
    d[@"expiresAt"] = @(self.expiresAt);
    return d;
}

+ (instancetype)sessionWithDictionary:(NSDictionary *)dict {
    NVAuthSession *s = [[NVAuthSession alloc] init];
    s.accessToken = dict[@"accessToken"];
    s.refreshToken = dict[@"refreshToken"];
    s.userId = dict[@"userId"];
    s.email = dict[@"email"];
    s.expiresAt = [dict[@"expiresAt"] doubleValue];
    return s;
}

@end

#pragma mark - NVAuthManager

@interface NVAuthManager ()
@property (nonatomic, assign) NVAuthState state;
@property (nonatomic, strong) NVAuthSession *session;
@property (nonatomic, copy) NSString *userCode;
@property (nonatomic, copy) NSString *verificationURL;
@property (nonatomic, copy) NSString *statusMessage;
@property (nonatomic, copy) NSString *deviceCode;
@property (nonatomic, copy) NSString *deviceNonce;
@property (nonatomic, copy) NSString *anonAccessToken;
@property (nonatomic, assign) NSTimeInterval anonExpiresAt;
@property (nonatomic, assign) NSTimeInterval deviceExpiresAt;
@property (nonatomic, assign) NSTimeInterval pollInterval;
@property (nonatomic, strong) NSTimer *pollTimer;
@property (nonatomic, assign) BOOL refreshing;
@property (nonatomic, strong) NSMutableArray *refreshWaiters;
@end

@implementation NVAuthManager

+ (instancetype)shared {
    static NVAuthManager *m = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ m = [[NVAuthManager alloc] init]; });
    return m;
}

- (void)postChange {
    [[NSNotificationCenter defaultCenter] postNotificationName:NVAuthStateChangedNotification object:self];
}

- (void)failWith:(NSString *)message {
    [self.pollTimer invalidate];
    self.pollTimer = nil;
    self.statusMessage = message;
    self.state = NVAuthStateError;
    [self postChange];
}

- (void)clearDeviceState {
    [self.pollTimer invalidate];
    self.pollTimer = nil;
    self.deviceCode = nil;
    self.deviceNonce = nil;
    self.userCode = nil;
    self.verificationURL = nil;
    self.deviceExpiresAt = 0;
}

- (void)finishSignInWithSession:(NVAuthSession *)s {
    NSData *data = [NSJSONSerialization dataWithJSONObject:[s dictionaryRepresentation] options:0 error:NULL];
    if (data) NVKeychainSave(data);
    self.session = s;
    self.anonAccessToken = nil;
    [self clearDeviceState];
    self.state = NVAuthStateSignedIn;
    self.statusMessage = @"Sesión iniciada";
    [self postChange];
}

- (void)clearSessionWithState:(NVAuthState)state message:(NSString *)message {
    NSLog(@"[NVAuth] sesión borrada, estado=%ld motivo=%@", (long)state, message ?: @"(sin motivo)");
    NVKeychainDelete();
    self.session = nil;
    [self clearDeviceState];
    self.state = state;
    self.statusMessage = message;
    [self postChange];
}

#pragma mark Restore / refresh / sign out

- (void)restore {
    NSData *data = NVKeychainLoad();
    id dict = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    if (![dict isKindOfClass:[NSDictionary class]]) {
        self.state = NVAuthStateSignedOut;
        return;
    }
    self.session = [NVAuthSession sessionWithDictionary:dict];
    NSLog(@"[NVAuth] sesión restaurada expiresAt=%.0f now=%.0f",
          self.session.expiresAt, [[NSDate date] timeIntervalSince1970]);
    self.state = NVAuthStateSignedIn;
    [self refreshSessionIfNeeded:^(BOOL ok) {}];
}

- (void)refreshSessionIfNeeded:(void (^)(BOOL))done {
    NVAuthSession *s = self.session;
    if (!s) { if (done) done(NO); return; }
    // expiresAt == 0 significa "fecha desconocida": se renueva igual
    if (s.expiresAt > 0 && !s.isExpired) { if (done) done(YES); return; }
    [self forceRefresh:done];
}

- (void)forceRefresh:(void (^)(BOOL))done {
    NVAuthSession *s = self.session;
    if (!s) { if (done) done(NO); return; }

    if (!self.refreshWaiters) self.refreshWaiters = [NSMutableArray array];
    if (done) [self.refreshWaiters addObject:[done copy]];
    if (self.refreshing) return;
    self.refreshing = YES;

    NVRequest(@"POST", @"/auth/v1/token?grant_type=refresh_token", nil,
              @{@"refresh_token": s.refreshToken ?: @""},
              ^(id json, NSInteger status, NSError *e) {
        NSDictionary *t = NVDict(json);
        BOOL ok = NO;
        if (!e && t[@"access_token"]) {
            s.accessToken = t[@"access_token"];
            s.refreshToken = t[@"refresh_token"] ?: s.refreshToken;
            s.expiresAt = NVTokenExpiry(t);
            [self finishSignInWithSession:s];
            ok = YES;
        } else if (status == 400 || status == 401 || status == 403) {
            [self clearSessionWithState:NVAuthStateNeedsLogin
                                message:@"La sesión caducó. Vuelve a iniciar sesión."];
        }

        self.refreshing = NO;
        NSArray *waiters = [self.refreshWaiters copy];
        [self.refreshWaiters removeAllObjects];
        for (void (^cb)(BOOL) in waiters) cb(ok);
    });
}

- (void)signOut {
    NSString *access = self.session.accessToken;
    if (access) {
        NVRequest(@"POST", @"/auth/v1/logout", access, @{}, ^(id j, NSInteger s, NSError *e) {});
    }
    [self clearSessionWithState:NVAuthStateSignedOut message:nil];
}

#pragma mark Device login

- (void)cancelDeviceLogin {
    [self clearDeviceState];
    if (self.state == NVAuthStateWaitingForApproval) {
        self.state = NVAuthStateSignedOut;
        self.statusMessage = nil;
        [self postChange];
    }
}

- (void)ensureAnonymous:(void (^)(NSError *))done {
    if (self.anonAccessToken && [[NSDate date] timeIntervalSince1970] < self.anonExpiresAt - 30) {
        done(nil);
        return;
    }
    // Las sesiones anónimas tienen límite de creación en el servidor: se reutilizan mientras vivan
    NVRequest(@"POST", @"/auth/v1/signup", nil, @{@"data": @{}}, ^(id json, NSInteger status, NSError *e) {
        if (e) { done(e); return; }
        NSDictionary *t = NVDict(json);
        if (!t[@"access_token"]) {
            done([NSError errorWithDomain:@"NVAuth" code:0
                                 userInfo:@{NSLocalizedDescriptionKey: @"Respuesta sin token anónimo"}]);
            return;
        }
        self.anonAccessToken = t[@"access_token"];
        self.anonExpiresAt = NVTokenExpiry(t);
        done(nil);
    });
}

- (void)startDeviceLogin {
    [self clearDeviceState];
    self.state = NVAuthStateWaitingForApproval;
    self.statusMessage = @"Preparando inicio de sesión…";
    [self postChange];

    [self ensureAnonymous:^(NSError *err) {
        if (err) { [self failWith:err.localizedDescription]; return; }

        self.deviceNonce = NVRandomNonce();
        if (self.deviceNonce.length == 0) {
            [self failWith:@"No se pudo generar un identificador seguro para el inicio de sesión."];
            return;
        }
        NSDictionary *body = @{
            @"p_device_nonce": self.deviceNonce,
            @"p_redirect_base_url": kDeviceLinkBase,
            @"p_device_type": @"tv",   // ver nota sobre el tipo de dispositivo
            @"p_device_name": [UIDevice currentDevice].name ?: @"iPad"
        };
        NVRequest(@"POST", @"/rest/v1/rpc/start_device_login_session", self.anonAccessToken, body,
                  ^(id json, NSInteger status, NSError *e) {
            if (e) { [self failWith:e.localizedDescription]; return; }
            NSDictionary *row = NVFirstRow(json);
            NSString *code = row[@"device_code"];
            if (code.length == 0) {
                [self failWith:@"El servidor no devolvió un código de inicio de sesión."];
                return;
            }
            self.deviceCode = code;
            NSString *raw = row[@"user_code"] ?: @"";
            self.userCode = raw.length == 6
                ? [NSString stringWithFormat:@"%@-%@", [raw substringToIndex:3], [raw substringFromIndex:3]]
                : raw;
            self.verificationURL = row[@"verification_uri_complete"];
            self.deviceExpiresAt = NVEpoch(row[@"expires_at"]);
            self.pollInterval = MAX(2.0, [row[@"poll_interval_seconds"] doubleValue]);
            self.statusMessage = @"Escanea el QR o entra a nuvio.tv/link y escribe el código";
            [self postChange];
            [self schedulePoll];
        });
    }];
}

- (void)schedulePoll {
    [self.pollTimer invalidate];
    self.pollTimer = [NSTimer scheduledTimerWithTimeInterval:self.pollInterval
                                                      target:self
                                                    selector:@selector(pollOnce)
                                                    userInfo:nil
                                                     repeats:NO];
}

- (void)pollOnce {
    if (self.state != NVAuthStateWaitingForApproval || !self.deviceCode) return;
    if (self.deviceExpiresAt > 0 && [[NSDate date] timeIntervalSince1970] > self.deviceExpiresAt) {
        [self failWith:@"El código caducó. Pide uno nuevo."];
        return;
    }
    NVRequest(@"POST", @"/rest/v1/rpc/poll_tv_login_session", self.anonAccessToken,
              @{@"p_code": self.deviceCode, @"p_device_nonce": self.deviceNonce},
              ^(id json, NSInteger status, NSError *e) {
        if (self.state != NVAuthStateWaitingForApproval) return;
        if (status == 401) {
            [self failWith:@"La sesión de inicio expiró. Vuelve a intentarlo."];
            return;
        }
        if (e) { [self schedulePoll]; return; }   // error transitorio: reintentar

        NSDictionary *row = NVFirstRow(json);
        NSString *s = [row[@"status"] lowercaseString];
        if (row[@"poll_interval_seconds"]) {
            self.pollInterval = MAX(2.0, [row[@"poll_interval_seconds"] doubleValue]);
        }
        if ([s isEqualToString:@"approved"]) {
            [self exchangeDeviceCode];
        } else if (s == nil || [s isEqualToString:@"pending"]) {
            [self schedulePoll];
        } else {
            // expired, used o cancelled
            [self failWith:@"El código ya no es válido. Pide uno nuevo."];
        }
    });
}

- (void)exchangeDeviceCode {
    self.statusMessage = @"Aprobado. Iniciando sesión…";
    [self postChange];
    NVRequest(@"POST", @"/functions/v1/tv-logins-exchange", self.anonAccessToken,
              @{@"code": self.deviceCode, @"device_nonce": self.deviceNonce},
              ^(id json, NSInteger status, NSError *e) {
        if (e) { [self failWith:e.localizedDescription]; return; }
        NSDictionary *t = NVDict(json);
        NSString *access = t[@"access_token"];
        NSString *refresh = t[@"refresh_token"];
        if (!access || !refresh) {
            [self failWith:@"El canje no devolvió tokens."];
            return;
        }
        NVRequest(@"GET", @"/auth/v1/user", access, nil, ^(id uj, NSInteger st, NSError *ue) {
            if (ue) { [self failWith:ue.localizedDescription]; return; }
            NSDictionary *u = NVDict(uj);
            NVAuthSession *s = [[NVAuthSession alloc] init];
            s.accessToken = access;
            s.refreshToken = refresh;
            s.userId = u[@"id"];
            s.email = u[@"email"];
            s.expiresAt = NVTokenExpiry(t);
            [self finishSignInWithSession:s];
        });
    });
}

@end
