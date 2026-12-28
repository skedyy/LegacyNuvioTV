#import "NVImageLoader.h"

@implementation NVImageLoader

+ (NSCache *)cache {
    static NSCache *c;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [[NSCache alloc] init]; c.countLimit = 120; });
    return c;
}

+ (NSString *)posterURL:(NSString *)poster size:(NSString *)size {
    if (![poster isKindOfClass:[NSString class]] || poster.length == 0) return nil;
    NSString *u = poster;
    for (NSString *s in @[@"small", @"medium", @"large"]) {
        u = [u stringByReplacingOccurrencesOfString:[NSString stringWithFormat:@"/poster/%@/", s]
                                         withString:[NSString stringWithFormat:@"/poster/%@/", size]];
    }
    if ([u hasSuffix:@"/img"]) u = [u stringByAppendingString:@".jpg"];
    return u;
}

+ (UIImage *)cachedURL:(NSString *)url {
    if (![url isKindOfClass:[NSString class]]) return nil;
    return [[self cache] objectForKey:url];
}

+ (void)loadURL:(NSString *)u completion:(void (^)(UIImage *))completion {
    if (![u isKindOfClass:[NSString class]] || u.length == 0) return;
    NSURL *url = [NSURL URLWithString:u];
    if (!url) return;

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    [req setValue:@"image/jpeg,image/png;q=0.9,*/*;q=0.1" forHTTPHeaderField:@"Accept"];
    [[[NSURLSession sharedSession] dataTaskWithRequest:req
        completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        UIImage *img = (!e && d) ? [UIImage imageWithData:d] : nil;
        if (!img) return;
        [[self cache] setObject:img forKey:u];
        dispatch_async(dispatch_get_main_queue(), ^{ completion(img); });
    }] resume];
}

+ (UIImage *)cachedPoster:(NSString *)poster size:(NSString *)size {
    return [self cachedURL:[self posterURL:poster size:size]];
}

+ (void)loadPoster:(NSString *)poster size:(NSString *)size completion:(void (^)(UIImage *))completion {
    NSString *u = [self posterURL:poster size:size];
    if (u) [self loadURL:u completion:completion];
}

+ (UIImage *)cachedPoster:(NSString *)poster { return [self cachedPoster:poster size:@"small"]; }

+ (void)loadPoster:(NSString *)poster completion:(void (^)(UIImage *))completion {
    [self loadPoster:poster size:@"small" completion:completion];
}

@end
