#import <AVKit/AVKit.h>

@interface NVAVPlayerViewController : AVPlayerViewController
// Se llama una sola vez si falla (error de AVPlayer o tiempo de espera)
@property (nonatomic, copy) void (^onFailure)(NSError *error);
// Para buscar subtítulos externos
@property (nonatomic, copy) NSString *subtitleType;
@property (nonatomic, copy) NSString *subtitleItemID;
- (instancetype)initWithURL:(NSURL *)url;
- (void)shutdown;
@property (nonatomic, assign) double startPosition;   // segundos; 0 = desde el principio
@property (nonatomic, copy) void (^onProgress)(double position, double duration);

@property (nonatomic, copy) NSArray *localSubtitles;   // @{ @"path", @"langName", @"addon", @"fmt" }

@end
