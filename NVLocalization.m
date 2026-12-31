// NVLocalization.m
#import "NVLocalization.h"

static NSString *const kNVLanguageKey = @"nv.app.language";
static NSBundle *gLangBundle = nil;

@implementation NVLocalization

+ (NSString *)preferredLanguage {
    return [[NSUserDefaults standardUserDefaults] stringForKey:kNVLanguageKey];
}

+ (void)setPreferredLanguage:(NSString *)code {
    if (code.length) {
        [[NSUserDefaults standardUserDefaults] setObject:code forKey:kNVLanguageKey];
    } else {
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:kNVLanguageKey];
    }
    gLangBundle = nil;   // se recalcula en la siguiente consulta
}

+ (NSBundle *)activeBundle {
    if (gLangBundle) return gLangBundle;
    NSString *code = [self preferredLanguage];
    NSString *path = code.length
        ? [[NSBundle mainBundle] pathForResource:code ofType:@"lproj"]
        : nil;
    gLangBundle = path ? [NSBundle bundleWithPath:path] : [NSBundle mainBundle];
    return gLangBundle;
}

+ (NSString *)stringForKey:(NSString *)key {
    NSString *s = [[self activeBundle] localizedStringForKey:key value:nil table:nil];
    if (![s isEqualToString:key]) return s;
    // Clave ausente en el idioma elegido: se prueba con el idioma del sistema
    return [[NSBundle mainBundle] localizedStringForKey:key value:key table:nil];
}

+ (NSArray *)supportedLanguages {
    return @[@"es", @"en"];
}

@end
