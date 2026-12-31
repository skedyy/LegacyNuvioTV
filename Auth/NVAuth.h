#import <Foundation/Foundation.h>

extern NSString *const NVAuthStateChangedNotification;

typedef NS_ENUM(NSInteger, NVAuthState) {
    NVAuthStateSignedOut = 0,
    NVAuthStateWaitingForApproval,
    NVAuthStateSignedIn,
    NVAuthStateNeedsLogin,
    NVAuthStateError
};

@interface NVAuthSession : NSObject
@property (nonatomic, copy) NSString *accessToken;
@property (nonatomic, copy) NSString *refreshToken;
@property (nonatomic, copy) NSString *userId;
@property (nonatomic, copy) NSString *email;
@property (nonatomic, assign) NSTimeInterval expiresAt;   // epoch en segundos
- (BOOL)isExpired;
- (NSDictionary *)dictionaryRepresentation;
+ (instancetype)sessionWithDictionary:(NSDictionary *)dict;
@end

@interface NVAuthManager : NSObject
@property (nonatomic, readonly) NVAuthState state;
@property (nonatomic, readonly, strong) NVAuthSession *session;
@property (nonatomic, readonly, copy) NSString *userCode;         // "XXX-XXX" para mostrar
@property (nonatomic, readonly, copy) NSString *verificationURL;  // contenido del QR
@property (nonatomic, readonly, copy) NSString *statusMessage;

+ (instancetype)shared;
- (void)restore;
- (void)startDeviceLogin;
- (void)cancelDeviceLogin;
- (void)refreshSessionIfNeeded:(void (^)(BOOL ok))done;
- (void)signOut;

- (void)forceRefresh:(void (^)(BOOL ok))done;
@end
