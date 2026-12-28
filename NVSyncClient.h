#import <Foundation/Foundation.h>

typedef void (^NVRPCCompletion)(id json, NSError *error);

@interface NVSyncClient : NSObject
+ (void)rpc:(NSString *)name params:(NSDictionary *)params completion:(NVRPCCompletion)done;
+ (void)restGET:(NSString *)pathAndQuery completion:(NVRPCCompletion)done;
@end
