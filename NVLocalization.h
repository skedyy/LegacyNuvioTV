// NVLocalization.h
#import <Foundation/Foundation.h>

#define NVL(key) [NVLocalization stringForKey:(key)]

@interface NVLocalization : NSObject
// Idioma elegido en Ajustes: @"es", @"en", o nil para el idioma del sistema
+ (NSString *)preferredLanguage;
+ (void)setPreferredLanguage:(NSString *)code;
+ (NSString *)stringForKey:(NSString *)key;
+ (NSArray *)supportedLanguages;
@end
