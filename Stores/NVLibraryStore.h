// NVLibraryStore.h
#import <Foundation/Foundation.h>

extern NSString *const NVLibraryChangedNotification;

@interface NVLibraryStore : NSObject
+ (instancetype)shared;
- (NSArray *)items;
- (BOOL)containsID:(NSString *)itemID;
- (void)addFromMeta:(NSDictionary *)meta;
- (void)removeID:(NSString *)itemID;
- (BOOL)isDirty;
- (NSArray *)rowsForPush;
- (void)markPushed;
- (void)applyCloudRows:(NSArray *)rows;
@property (nonatomic, copy) NSString *collectionsRawJSON;
@end
