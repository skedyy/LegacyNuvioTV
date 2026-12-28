#import "NVSyncClient.h"
#import "NVAuth.h"

static NSString *const kSyncAPIBase = @"https://api.nuvio.tv";
static NSString *const kSyncPublishableKey = @"sb_publishable_1Clq8rlTVACkdcZuqr6_AD__xUUC_EN";

@implementation NVSyncClient

+ (void)failNoSession:(NVRPCCompletion)done {
    dispatch_async(dispatch_get_main_queue(), ^{
        done(nil, [NSError errorWithDomain:@"NVSync" code:401
                                  userInfo:@{NSLocalizedDescriptionKey: @"No hay sesión"}]);
    });
}

+ (NSMutableURLRequest *)requestFor:(NSString *)url method:(NSString *)method
                            session:(NVAuthSession *)s {
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    req.HTTPMethod = method;
    req.timeoutInterval = 30;
    [req setValue:kSyncPublishableKey forHTTPHeaderField:@"apikey"];
    [req setValue:[@"Bearer " stringByAppendingString:s.accessToken]
          forHTTPHeaderField:@"Authorization"];
    return req;
}

+ (void)send:(NSMutableURLRequest *)req label:(NSString *)label done:(NVRPCCompletion)done {
    [[[NSURLSession sharedSession] dataTaskWithRequest:req
                                     completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSInteger status = [(NSHTTPURLResponse *)resp statusCode];
        id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        if (!err && status >= 400) {
            NSDictionary *d = [json isKindOfClass:[NSDictionary class]] ? json : @{};
            NSString *msg = d[@"message"] ?: d[@"msg"]
                            ?: [NSString stringWithFormat:@"HTTP %ld en %@", (long)status, label];
            err = [NSError errorWithDomain:@"NVSync" code:status
                                  userInfo:@{NSLocalizedDescriptionKey: msg}];
        }
        NSLog(@"[NVSync] %@ -> HTTP %ld %@", label, (long)status,
              err ? err.localizedDescription : @"ok");
        dispatch_async(dispatch_get_main_queue(), ^{ done(json, err); });
    }] resume];
}

+ (void)rpc:(NSString *)name params:(NSDictionary *)params completion:(NVRPCCompletion)done {
    [self rpc:name params:params retry:YES completion:done];
}

+ (void)rpc:(NSString *)name params:(NSDictionary *)params
      retry:(BOOL)retry completion:(NVRPCCompletion)done {
    NVAuthSession *s = [NVAuthManager shared].session;
    if (s.accessToken.length == 0) { [self failNoSession:done]; return; }

    NSString *url = [NSString stringWithFormat:@"%@/rest/v1/rpc/%@", kSyncAPIBase, name];
    NSMutableURLRequest *req = [self requestFor:url method:@"POST" session:s];
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:(params ?: @{}) options:0 error:NULL];

    [self send:req label:name done:^(id json, NSError *err) {
        if (retry && err.code == 401 && [err.domain isEqualToString:@"NVSync"]) {
            [[NVAuthManager shared] forceRefresh:^(BOOL ok) {
                if (ok) [self rpc:name params:params retry:NO completion:done];
                else done(json, err);
            }];
            return;
        }
        done(json, err);
    }];
}

+ (void)restGET:(NSString *)pathAndQuery completion:(NVRPCCompletion)done {
    [self restGET:pathAndQuery retry:YES completion:done];
}

+ (void)restGET:(NSString *)pathAndQuery retry:(BOOL)retry completion:(NVRPCCompletion)done {
    NVAuthSession *s = [NVAuthManager shared].session;
    if (s.accessToken.length == 0) { [self failNoSession:done]; return; }

    NSString *url = [NSString stringWithFormat:@"%@/rest/v1/%@", kSyncAPIBase, pathAndQuery];
    NSString *table = [[pathAndQuery componentsSeparatedByString:@"?"] firstObject];
    NSMutableURLRequest *req = [self requestFor:url method:@"GET" session:s];

    [self send:req label:[@"rest " stringByAppendingString:table] done:^(id json, NSError *err) {
        if (retry && err.code == 401 && [err.domain isEqualToString:@"NVSync"]) {
            [[NVAuthManager shared] forceRefresh:^(BOOL ok) {
                if (ok) [self restGET:pathAndQuery retry:NO completion:done];
                else done(json, err);
            }];
            return;
        }
        done(json, err);
    }];
}

@end
