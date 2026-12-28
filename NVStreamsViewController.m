#import "NVStreamsViewController.h"
#import "NVHistoryStore.h"
#import "NVAddonStore.h"
#import <MobileVLCKit/MobileVLCKit.h>
#import "NVAVPlayerViewController.h"
#import "NVSubtitles.h"
#import "NVSubtitlePickerViewController.h"
#import <QuartzCore/QuartzCore.h>

// 1 = probablemente reproduce, 0 = desconocido, -1 = probablemente no
static NSInteger NVPlayability(NSString *urlString, NSString *text) {
    NSString *lower = [text lowercaseString];
    for (NSString *bad in @[@"hevc", @"x265", @"h265", @"h.265", @"av1",
                            @"hdr", @"dolby vision", @"2160", @"4k"]) {
        if ([lower rangeOfString:bad].location != NSNotFound) return -1;
    }
    NSString *path = [[[NSURL URLWithString:urlString] path] lowercaseString] ?: @"";
    if ([path hasSuffix:@".mkv"] || [path hasSuffix:@".avi"] || [path hasSuffix:@".webm"]) return -1;
    if ([path hasSuffix:@".mp4"] || [path hasSuffix:@".m4v"] ||
        [path hasSuffix:@".mov"] || [path hasSuffix:@".m3u8"]) return 1;
    return 0;
}

static NSString *NVOneLine(id v) {
    if (![v isKindOfClass:[NSString class]]) return @"";
    NSString *s = [(NSString *)v stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    s = [s stringByReplacingOccurrencesOfString:@"\n" withString:@" · "];
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}
static BOOL NVIsHLS(NSURL *url) {
    return [[[url absoluteString] lowercaseString] rangeOfString:@".m3u8"].location != NSNotFound;
}

static BOOL NVLikelyUnsupportedByAV(NSURL *url) {
    NSString *ext = [[[url path] pathExtension] lowercaseString];
    return [@[@"mkv", @"avi", @"webm", @"flv", @"wmv", @"ogv", @"mpg", @"mpeg"] containsObject:ext];
}

@interface NVGradientView : UIView
@end

@implementation NVGradientView
+ (Class)layerClass { return [CAGradientLayer class]; }
@end

static UIView *NVGradientBar(CGRect frame, BOOL darkAtTop) {
    NVGradientView *v = [[NVGradientView alloc] initWithFrame:frame];
    UIColor *dark = [UIColor colorWithWhite:0.0 alpha:0.8];
    UIColor *clear = [UIColor clearColor];
    CAGradientLayer *g = (CAGradientLayer *)v.layer;
    g.colors = darkAtTop ? @[(id)dark.CGColor, (id)clear.CGColor]
                         : @[(id)clear.CGColor, (id)dark.CGColor];
    return v;
}

@interface NVStreamsViewController ()
@property (nonatomic, strong) NSTimer *vlcProgressTimer;
@property (nonatomic, assign) BOOL vlcResumeApplied;
@property (nonatomic, assign) NSInteger vlcTicks;
@property (nonatomic, assign) double resumePosition;
@end

@interface NVStreamsViewController () <VLCMediaPlayerDelegate>
@property (nonatomic, copy) NSString *type;
@property (nonatomic, copy) NSString *itemID;
@property (nonatomic, strong) NSMutableArray *streams;
@property (nonatomic, assign) NSInteger pending;
@property (nonatomic, assign) NSInteger skipped;
@property (nonatomic, copy) NSString *status;

@property (nonatomic, strong) UIView *videoView;
@property (nonatomic, strong) UIView *touchOverlayView;
@property (nonatomic, strong) UIButton *audioButton;
@property (nonatomic, strong) UIButton *subtitlesButton;
@property (nonatomic, strong) UIButton *aspectButton;
@property (nonatomic, strong) NSTimer *progressTimer;
@property (nonatomic, assign) NSInteger aspectIndex;
@property (nonatomic, assign) BOOL isSeeking;


// Propiedades de MobileVLCKit y Controles Ocultables
@property (nonatomic, strong) VLCMediaPlayer *vlcPlayer;
@property (nonatomic, strong) UIViewController *playerContainerVC;
@property (nonatomic, strong) UISlider *timeSlider;
@property (nonatomic, strong) UIButton *playPauseButton;
@property (nonatomic, strong) UILabel *elapsedLabel;
@property (nonatomic, strong) UILabel *remainingLabel;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIView *topBar;
@property (nonatomic, strong) UIView *bottomBar;
@property (nonatomic, strong) NSTimer *hideControlsTimer;
@property (nonatomic, assign) BOOL controlsVisible;

- (void)stopVLCPlayer;
@end

@implementation NVStreamsViewController

- (instancetype)initWithType:(NSString *)type itemID:(NSString *)itemID title:(NSString *)title {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        _type = [type copy];
        _itemID = [itemID copy];
        _streams = [NSMutableArray array];
        self.title = title ?: @"Streams";
    }
    return self;
}

- (void)dealloc {
    [self stopVLCPlayer];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.status = @"Buscando streams…";
    [self fetchStreams];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.playerContainerVC && !self.playerContainerVC.presentingViewController) {
        [self stopVLCPlayer];
    }
}

#pragma mark - Fetch de Streams

- (void)fetchStreams {
    NSArray *addons = [[NVAddonStore shared] streamAddonsForType:self.type itemID:self.itemID];
    if (addons.count == 0) {
        self.status = @"Ningún addon compatible con este título.";
        [self.tableView reloadData];
        return;
    }
    self.pending = addons.count;

    NSCharacterSet *allowed = [NSCharacterSet URLPathAllowedCharacterSet];
    NSString *tp = [self.type stringByAddingPercentEncodingWithAllowedCharacters:allowed];
    NSString *ip = [self.itemID stringByAddingPercentEncodingWithAllowedCharacters:allowed];

    for (NSDictionary *a in addons) {
        NSString *addonName = a[@"name"];
        NSURL *url = [NSURL URLWithString:
            [NSString stringWithFormat:@"%@/stream/%@/%@.json", a[@"base"], tp, ip]];
        if (!url) { [self finishWithStreams:@[] skipped:0]; continue; }

        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
        req.timeoutInterval = 30;
        [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];

        [[[NSURLSession sharedSession] dataTaskWithRequest:req
            completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            NSMutableArray *parsed = [NSMutableArray array];
            NSInteger skipped = 0;

            if (!err && data && [(NSHTTPURLResponse *)resp statusCode] == 200) {
                id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                NSArray *arr = [json isKindOfClass:[NSDictionary class]] ? json[@"streams"] : nil;
                if ([arr isKindOfClass:[NSArray class]]) {
                    for (id item in arr) {
                        if (![item isKindOfClass:[NSDictionary class]]) continue;
                        NSString *u = item[@"url"];
                        BOOL direct = [u isKindOfClass:[NSString class]] &&
                                      ([u hasPrefix:@"http://"] || [u hasPrefix:@"https://"]);
                        if (!direct) { skipped++; continue; }

                        NSDictionary *hints = [item[@"behaviorHints"] isKindOfClass:[NSDictionary class]]
                                              ? item[@"behaviorHints"] : nil;
                        BOOL notWeb = [hints[@"notWebReady"] isEqual:@YES];

                        NSString *name = NVOneLine(item[@"name"]);
                        NSString *desc = NVOneLine(item[@"title"]);
                        if (desc.length == 0) desc = NVOneLine(item[@"description"]);
                        if (name.length == 0) name = addonName;

                        NSInteger p = NVPlayability(u, [NSString stringWithFormat:@"%@ %@", name, desc]);
                        if (notWeb) p = -1;

                        [parsed addObject:@{ @"url": u, @"name": name,
                                             @"detail": [NSString stringWithFormat:@"%@ — %@", addonName, desc],
                                             @"p": @(p) }];
                    }
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                [self finishWithStreams:parsed skipped:skipped];
            });
        }] resume];
    }
}

- (void)finishWithStreams:(NSArray *)parsed skipped:(NSInteger)skipped {
    [self.streams addObjectsFromArray:parsed];
    [self.streams sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSInteger pa = [a[@"p"] integerValue], pb = [b[@"p"] integerValue];
        if (pa > pb) return NSOrderedAscending;
        if (pa < pb) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    self.skipped += skipped;
    self.pending--;
    if (self.pending <= 0 && self.streams.count == 0) {
        self.status = self.skipped > 0
            ? @"Sin streams reproducibles (solo había P2P o sin URL directa)."
            : @"Sin resultados.";
    }
    [self.tableView reloadData];
}

#pragma mark - Table View

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return self.streams.count > 0 ? self.streams.count : 1;
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    return self.streams.count > 0 ? 64 : 44;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    static NSString *cid = @"streamCell";
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
        cell.detailTextLabel.numberOfLines = 2;
    }
    if (self.streams.count == 0) {
        cell.textLabel.text = self.status;
        cell.textLabel.numberOfLines = 0;
        cell.detailTextLabel.text = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    NSDictionary *s = self.streams[ip.row];
    NSInteger p = [s[@"p"] integerValue];
    NSString *mark = p > 0 ? @"✓" : (p < 0 ? @"✗" : @"?");
    cell.textLabel.numberOfLines = 1;
    cell.textLabel.text = [NSString stringWithFormat:@"%@ %@", mark, s[@"name"]];
    cell.detailTextLabel.text = s[@"detail"];
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (self.streams.count == 0) return;
    NSDictionary *s = self.streams[ip.row];
    NSURL *url = [NSURL URLWithString:s[@"url"]];
    if (!url) return;

    if ([s[@"p"] integerValue] < 0) {
        UIAlertController *a = [UIAlertController
            alertControllerWithTitle:@"Archivo pesado o 4K"
                             message:@"Este contenido es exigente para el iPad mini 1. ¿Intentar reproducir con VLC?"
                      preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];
        [a addAction:[UIAlertAction actionWithTitle:@"Intentar" style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *x) { [self playURL:url]; }]];
        [self presentViewController:a animated:YES completion:nil];
    } else {
        [self playURL:url];
    }
}

#pragma mark - Reproductor

#pragma mark - Selección de motor

- (void)playURL:(NSURL *)url {
    NSLog(@"[NV] stream: %@", url);
    [self stopVLCPlayer];
    [self recordHistory];
    if (NVLikelyUnsupportedByAV(url)) {
        [self playWithVLC:url];
    } else {
        [self playWithAV:url];
    }
}

- (void)recordHistory {
    if (!self.historyMeta) return;
    [[NVHistoryStore shared] recordStartWithMeta:self.historyMeta
                                          itemID:self.itemID
                                          season:self.season
                                         episode:self.episode];
}

- (void)playWithAV:(NSURL *)url {
    NVAVPlayerViewController *avc = [[NVAVPlayerViewController alloc] initWithURL:url];
    avc.subtitleType = self.type;
    avc.subtitleItemID = self.itemID;

    NSString *iid = self.itemID;
    avc.startPosition = [[NVHistoryStore shared] resumePositionForItemID:iid];
    avc.onProgress = ^(double pos, double dur) {
        [[NVHistoryStore shared] updatePosition:pos duration:dur forItemID:iid];
    };

    __weak NVAVPlayerViewController *weakAV = avc;
    BOOL hls = NVIsHLS(url);
    avc.onFailure = ^(NSError *error) {
        NVAVPlayerViewController *strongAV = weakAV;
        void (^next)(void) = ^{
            if (hls) [self showAVError:error];
            else [self playWithVLC:url];
        };
        if (strongAV.presentingViewController) {
            [strongAV dismissViewControllerAnimated:YES completion:next];
        } else {
            next();
        }
    };
    [self presentViewController:avc animated:YES completion:nil];
}

#pragma mark - Progreso con VLC

- (void)playWithVLC:(NSURL *)url {
    [self playWithVLCCore:url];
    [self startVLCProgressTracking];
}

- (void)startVLCProgressTracking {
    [self.vlcProgressTimer invalidate];
    self.resumePosition = [[NVHistoryStore shared] resumePositionForItemID:self.itemID];
    self.vlcResumeApplied = (self.resumePosition <= 0);
    self.vlcTicks = 0;
    self.vlcProgressTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                             target:self
                                                           selector:@selector(vlcProgressTick:)
                                                           userInfo:nil
                                                            repeats:YES];
}

- (void)vlcProgressTick:(NSTimer *)timer {
    self.vlcTicks++;
    VLCMediaPlayer *p = self.vlcPlayer;
    BOOL presented = self.playerContainerVC.presentingViewController != nil;
    if (!p || (self.vlcTicks > 8 && !presented)) {
        [timer invalidate];
        if (self.vlcProgressTimer == timer) self.vlcProgressTimer = nil;
        return;
    }
    if (![p isPlaying]) return;

    double dur = [[[p media] length] intValue] / 1000.0;
    double pos = [[p time] intValue] / 1000.0;
    if (dur <= 0) return;

    if (!self.vlcResumeApplied) {
        self.vlcResumeApplied = YES;
        if (self.resumePosition < dur * 0.95 && [p isSeekable]) {
            [p setPosition:(float)(self.resumePosition / dur)];
        }
        return;
    }
    if (self.vlcTicks % 3 == 0) {
        [[NVHistoryStore shared] updatePosition:pos duration:dur forItemID:self.itemID];
    }
}

- (void)showAVError:(NSError *)error {
    NSString *msg = error
        ? [NSString stringWithFormat:@"%@\n(%@ %ld)", error.localizedDescription,
           error.domain, (long)error.code]
        : @"Error desconocido";
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"No se pudo reproducir"
                                                               message:msg
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)playWithVLCCore:(NSURL *)url {
    [self stopVLCPlayer];

    NSString *raw = [[url absoluteString]
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSURL *playURL = [NSURL URLWithString:raw];

    if (!playURL) {
        [self showPlaybackErrorAlert];
        return;
    }

    UIViewController *vc = [[UIViewController alloc] init];
    vc.view.backgroundColor = [UIColor blackColor];
    vc.modalPresentationStyle = UIModalPresentationFullScreen;
    self.playerContainerVC = vc;

    UIView *videoView = [[UIView alloc] initWithFrame:vc.view.bounds];
    videoView.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                UIViewAutoresizingFlexibleHeight;
    videoView.backgroundColor = [UIColor blackColor];
    [vc.view addSubview:videoView];
    self.videoView = videoView;

    UIView *overlay = [[UIView alloc] initWithFrame:vc.view.bounds];
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                               UIViewAutoresizingFlexibleHeight;
    overlay.backgroundColor = [UIColor clearColor];
    [vc.view addSubview:overlay];
    self.touchOverlayView = overlay;

    VLCMediaPlayer *player = [[VLCMediaPlayer alloc] init];
    player.drawable = videoView;
    player.delegate = self;
    self.vlcPlayer = player;

    VLCMedia *media = [VLCMedia mediaWithURL:playURL];
    [media addOptions:@{
        @"network-caching": @3000,
        @"live-caching": @3000
    }];
    player.media = media;

    [self buildPlayerControlsInView:vc.view];

    UITapGestureRecognizer *tap =
        [[UITapGestureRecognizer alloc] initWithTarget:self
                                                action:@selector(handleVideoTap)];
    tap.cancelsTouchesInView = NO;
    [overlay addGestureRecognizer:tap];

    self.controlsVisible = YES;
    self.aspectIndex = 0; // 0 = original, 1 = 16:9, 2 = 4:3
    [self resetHideTimer];

    [self presentViewController:vc animated:YES completion:^{
        // Evita reproducir un player que se haya cerrado antes del completion.
        if (self.vlcPlayer == player && self.playerContainerVC == vc) {
            [player play];
        }
    }];
}

- (void)buildPlayerControlsInView:(UIView *)view {
    CGFloat width = CGRectGetWidth(view.bounds);
    CGFloat height = CGRectGetHeight(view.bounds);
    UIColor *vlcOrange = [UIColor colorWithRed:1.0 green:0.5 blue:0.0 alpha:1.0];

    // Barra superior
    self.topBar = NVGradientBar(CGRectMake(0, 0, width, 80), YES);
    self.topBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [view addSubview:self.topBar];

    UIButton *close = [self buttonWithTitle:@"Cerrar"
                                      frame:CGRectMake(12, 30, 72, 34)
                                     target:@selector(closePlayerTapped)];
    [self.topBar addSubview:close];

    // Distintivo que identifica el motor VLC
    UILabel *badge = [[UILabel alloc] initWithFrame:CGRectMake(92, 36, 46, 22)];
    badge.text = @"VLC";
    badge.textAlignment = NSTextAlignmentCenter;
    badge.font = [UIFont boldSystemFontOfSize:12.0];
    badge.textColor = [UIColor blackColor];
    badge.backgroundColor = vlcOrange;
    badge.layer.cornerRadius = 5.0;
    badge.clipsToBounds = YES;
    [self.topBar addSubview:badge];

    self.titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(146, 30, MAX((CGFloat)0, width - 446), 34)];
    self.titleLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.titleLabel.text = self.title;
    self.titleLabel.textColor = [UIColor whiteColor];
    self.titleLabel.font = [UIFont boldSystemFontOfSize:15.0];
    self.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.topBar addSubview:self.titleLabel];

    self.subtitlesButton = [self buttonWithTitle:@"Subtítulos"
                                           frame:CGRectMake(width - 262, 30, 92, 34)
                                          target:@selector(subtitlesTapped)];
    self.subtitlesButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [self.topBar addSubview:self.subtitlesButton];

    self.audioButton = [self buttonWithTitle:@"Audio"
                                       frame:CGRectMake(width - 164, 30, 70, 34)
                                      target:@selector(audioTapped)];
    self.audioButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [self.topBar addSubview:self.audioButton];

    self.aspectButton = [self buttonWithTitle:@"Aspecto"
                                        frame:CGRectMake(width - 86, 30, 78, 34)
                                       target:@selector(toggleAspectTapped)];
    self.aspectButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [self.topBar addSubview:self.aspectButton];

    // Barra inferior: tiempo transcurrido, progreso y tiempo restante
    self.bottomBar = NVGradientBar(CGRectMake(0, height - 72, width, 72), NO);
    self.bottomBar.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                      UIViewAutoresizingFlexibleTopMargin;
    [view addSubview:self.bottomBar];

    self.elapsedLabel = [self timeLabelWithFrame:CGRectMake(14, 30, 64, 22)
                                       alignment:NSTextAlignmentLeft];
    self.elapsedLabel.autoresizingMask = UIViewAutoresizingFlexibleRightMargin;
    [self.bottomBar addSubview:self.elapsedLabel];

    self.timeSlider = [[UISlider alloc] initWithFrame:CGRectMake(84, 28, width - 168, 30)];
    self.timeSlider.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.timeSlider.minimumValue = 0.0f;
    self.timeSlider.maximumValue = 1.0f;
    self.timeSlider.minimumTrackTintColor = vlcOrange;  // progreso en naranja VLC
    self.timeSlider.maximumTrackTintColor = [UIColor colorWithWhite:1.0 alpha:0.3];
    [self.timeSlider addTarget:self
                        action:@selector(sliderTouchDown:)
              forControlEvents:UIControlEventTouchDown];
    [self.timeSlider addTarget:self
                        action:@selector(sliderChanged:)
              forControlEvents:UIControlEventValueChanged];
    [self.timeSlider addTarget:self
                        action:@selector(sliderTouchUp:)
              forControlEvents:UIControlEventTouchUpInside |
                               UIControlEventTouchUpOutside |
                               UIControlEventTouchCancel];
    [self.bottomBar addSubview:self.timeSlider];

    self.remainingLabel = [self timeLabelWithFrame:CGRectMake(width - 78, 30, 64, 22)
                                         alignment:NSTextAlignmentRight];
    self.remainingLabel.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [self.bottomBar addSubview:self.remainingLabel];

    // Botón central de reproducir/pausa, como en AVPlayer
    self.playPauseButton = [self buttonWithTitle:@"❚❚"
                                           frame:CGRectMake((width - 76) / 2.0, (height - 76) / 2.0, 76, 76)
                                          target:@selector(playPauseTapped)];
    self.playPauseButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
                                            UIViewAutoresizingFlexibleRightMargin |
                                            UIViewAutoresizingFlexibleTopMargin |
                                            UIViewAutoresizingFlexibleBottomMargin;
    self.playPauseButton.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.45];
    self.playPauseButton.layer.cornerRadius = 38.0;
    self.playPauseButton.titleLabel.font = [UIFont systemFontOfSize:28.0];
    [view addSubview:self.playPauseButton];
}

- (UIButton *)buttonWithTitle:(NSString *)title
                        frame:(CGRect)frame
                       target:(SEL)selector {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.frame = frame;
    button.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.15];
    button.layer.cornerRadius = 8.0;
    button.clipsToBounds = YES;
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:14.0];
    [button addTarget:self
               action:selector
     forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (UILabel *)timeLabelWithFrame:(CGRect)frame alignment:(NSTextAlignment)alignment {
    UILabel *label = [[UILabel alloc] initWithFrame:frame];
    label.textColor = [UIColor whiteColor];
    label.font = [UIFont systemFontOfSize:13.0];
    label.textAlignment = alignment;
    label.text = @"0:00";
    return label;
}

#pragma mark - Progreso y gestos

- (void)startProgressTimer {
    [self.progressTimer invalidate];
    self.progressTimer = [NSTimer scheduledTimerWithTimeInterval:0.5
                                                           target:self
                                                         selector:@selector(updateProgress)
                                                         userInfo:nil
                                                          repeats:YES];
}

- (void)updateProgress {
    if (!self.vlcPlayer || self.isSeeking) return;

    float position = self.vlcPlayer.position;
    if (isfinite(position) && position >= 0.0f && position <= 1.0f) {
        self.timeSlider.value = position;
    }

    double dur = [[[self.vlcPlayer media] length] intValue] / 1000.0;
    double pos = [[self.vlcPlayer time] intValue] / 1000.0;
    self.elapsedLabel.text = [NVHistoryStore clock:pos];
    self.remainingLabel.text = dur > 0
        ? [@"-" stringByAppendingString:[NVHistoryStore clock:MAX(dur - pos, 0)]]
        : @"--:--";

    [self.playPauseButton setTitle:(self.vlcPlayer.isPlaying ? @"❚❚" : @"▶")
                          forState:UIControlStateNormal];
}

- (void)sliderChanged:(UISlider *)sender {
    [self resetHideTimer];
    if (!self.vlcPlayer) return;

    self.vlcPlayer.position = sender.value;
    double dur = [[[self.vlcPlayer media] length] intValue] / 1000.0;
    self.elapsedLabel.text = [NVHistoryStore clock:sender.value * dur];
}

- (void)sliderTouchDown:(UISlider *)sender {
    self.isSeeking = YES;
    [self resetHideTimer];
}


- (void)sliderTouchUp:(UISlider *)sender {
    self.isSeeking = NO;
    [self resetHideTimer];
}

- (void)applyControlsVisible:(BOOL)visible {
    self.controlsVisible = visible;
    CGFloat alpha = visible ? 1.0 : 0.0;
    [UIView animateWithDuration:0.25 animations:^{
        self.topBar.alpha = alpha;
        self.bottomBar.alpha = alpha;
        self.playPauseButton.alpha = alpha;
    }];
    if (visible) {
        [self resetHideTimer];
    } else {
        [self.hideControlsTimer invalidate];
        self.hideControlsTimer = nil;
    }
}

- (void)handleVideoTap {
    [self applyControlsVisible:!self.controlsVisible];
}

- (void)hideControls {
    if (self.controlsVisible) [self applyControlsVisible:NO];
}

- (void)resetHideTimer {
    [self.hideControlsTimer invalidate];
    self.hideControlsTimer =
        [NSTimer scheduledTimerWithTimeInterval:4.0
                                         target:self
                                       selector:@selector(hideControls)
                                       userInfo:nil
                                        repeats:NO];
}


#pragma mark - Controles de reproducción

- (void)playPauseTapped {
    [self resetHideTimer];
    if (!self.vlcPlayer) return;

    if (self.vlcPlayer.isPlaying) {
        [self.vlcPlayer pause];
    } else {
        [self.vlcPlayer play];
    }

    [self updateProgress];
}

- (void)toggleAspectTapped {
    [self resetHideTimer];
    if (!self.vlcPlayer) return;

    self.aspectIndex = (self.aspectIndex + 1) % 3;

    switch (self.aspectIndex) {
        case 0:
            // Proporción original del video; no se fuerza la resolución de salida.
            self.vlcPlayer.videoAspectRatio = NULL;
            [self.aspectButton setTitle:@"Aspecto" forState:UIControlStateNormal];
            break;
        case 1:
            self.vlcPlayer.videoAspectRatio = "16:9";
            [self.aspectButton setTitle:@"16:9" forState:UIControlStateNormal];
            break;
        default:
            self.vlcPlayer.videoAspectRatio = "4:3";
            [self.aspectButton setTitle:@"4:3" forState:UIControlStateNormal];
            break;
    }
}

#pragma mark - Pistas de audio y subtítulos

- (NSArray *)playerArrayForSelector:(NSString *)selectorName {
    SEL selector = NSSelectorFromString(selectorName);
    if (![self.vlcPlayer respondsToSelector:selector]) return nil;

    IMP imp = [self.vlcPlayer methodForSelector:selector];
    id (*function)(id, SEL) = (void *)imp;
    id value = function(self.vlcPlayer, selector);

    return [value isKindOfClass:[NSArray class]] ? value : nil;
}

- (NSArray *)audioNames {
    return [self playerArrayForSelector:@"audioTrackNames"];
}

- (NSArray *)audioIndexes {
    return [self playerArrayForSelector:@"audioTrackIndexes"];
}

- (NSArray *)subtitleNames {
    return [self playerArrayForSelector:@"videoSubtitlesNames"];
}

- (NSArray *)subtitleIndexes {
    return [self playerArrayForSelector:@"videoSubtitlesIndexes"];
}

- (void)setPlayerInteger:(NSInteger)value forKey:(NSString *)key {
    @try {
        [self.vlcPlayer setValue:@(value) forKey:key];
    } @catch (NSException *exception) {
        NSLog(@"MobileVLCKit no expone %@: %@", key, exception);
    }
}

- (NSInteger)playerIntegerForKey:(NSString *)key {
    @try {
        return [[self.vlcPlayer valueForKey:key] integerValue];
    } @catch (NSException *exception) {
        return NSIntegerMin;
    }
}

- (void)showTrackSheetWithTitle:(NSString *)title
                          names:(NSArray *)names
                        indexes:(NSArray *)indexes
                    currentKey:(NSString *)currentKey
                       offTitle:(NSString *)offTitle
                         offKey:(NSString *)offKey
                         anchor:(UIView *)anchor {
    if (!self.vlcPlayer) return;

    UIAlertController *sheet =
        [UIAlertController alertControllerWithTitle:title
                                            message:nil
                                     preferredStyle:UIAlertControllerStyleActionSheet];

    if (offTitle && offKey) {
        [sheet addAction:[UIAlertAction actionWithTitle:offTitle
                                                 style:UIAlertActionStyleDestructive
                                               handler:^(UIAlertAction *action) {
            [self setPlayerInteger:-1 forKey:offKey];
        }]];
    }

    if (names.count && indexes.count && names.count == indexes.count) {
        for (NSUInteger i = 0; i < names.count; i++) {
            NSString *name = [names[i] isKindOfClass:[NSString class]]
                ? names[i] : [NSString stringWithFormat:@"Pista %lu", (unsigned long)i];
            NSInteger trackIndex = [indexes[i] integerValue];

            [sheet addAction:[UIAlertAction actionWithTitle:name
                                                     style:UIAlertActionStyleDefault
                                                   handler:^(UIAlertAction *action) {
                [self setPlayerInteger:trackIndex forKey:currentKey];
            }]];
        }
    } else {
        [sheet addAction:[UIAlertAction actionWithTitle:@"No hay pistas disponibles"
                                                 style:UIAlertActionStyleDefault
                                               handler:nil]];
    }

    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancelar"
                                             style:UIAlertActionStyleCancel
                                           handler:nil]];

    UIPopoverPresentationController *popover = sheet.popoverPresentationController;
    if (popover) {
        popover.sourceView = anchor ?: self.playerContainerVC.view;
        popover.sourceRect = anchor ? anchor.bounds :
            CGRectMake(CGRectGetMidX(self.playerContainerVC.view.bounds),
                       CGRectGetMidY(self.playerContainerVC.view.bounds), 1, 1);
        popover.permittedArrowDirections = anchor ? UIPopoverArrowDirectionAny : 0;
    }

    [self.playerContainerVC presentViewController:sheet animated:YES completion:nil];
}

- (void)audioTapped {
    [self resetHideTimer];

    [self showTrackSheetWithTitle:@"Pista de audio"
                            names:[self audioNames]
                          indexes:[self audioIndexes]
                       currentKey:@"currentAudioTrackIndex"
                          offTitle:nil
                            offKey:nil
                            anchor:self.audioButton];
}

- (void)subtitlesTapped {
    [self resetHideTimer];

    UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"Subtítulos"
                                                                  message:nil
                                                           preferredStyle:UIAlertControllerStyleActionSheet];
    [menu addAction:[UIAlertAction actionWithTitle:@"Pistas del vídeo"
                                             style:UIAlertActionStyleDefault
                                           handler:^(UIAlertAction *a) {
        [self showTrackSheetWithTitle:@"Subtítulos"
                                names:[self subtitleNames]
                              indexes:[self subtitleIndexes]
                           currentKey:@"currentVideoSubTitleIndex"
                              offTitle:@"Desactivar subtítulos"
                                offKey:@"currentVideoSubTitleIndex"
                                anchor:self.subtitlesButton];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Subtítulos externos…"
                                             style:UIAlertActionStyleDefault
                                           handler:^(UIAlertAction *a) {
        [self pickExternalSubtitleForVLC];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Cancelar"
                                             style:UIAlertActionStyleCancel
                                           handler:nil]];

    UIPopoverPresentationController *pop = menu.popoverPresentationController;
    if (pop) {
        pop.sourceView = self.subtitlesButton ?: self.playerContainerVC.view;
        pop.sourceRect = self.subtitlesButton ? self.subtitlesButton.bounds :
            CGRectMake(CGRectGetMidX(self.playerContainerVC.view.bounds),
                       CGRectGetMidY(self.playerContainerVC.view.bounds), 1, 1);
    }
    [self.playerContainerVC presentViewController:menu animated:YES completion:nil];
}

#pragma mark - Cierre y errores

- (void)closePlayerTapped {
    UIViewController *vc = self.playerContainerVC;
    [self stopVLCPlayer];

    if (vc) {
        [vc dismissViewControllerAnimated:YES completion:nil];
    }

    self.playerContainerVC = nil;
}

- (void)stopVLCPlayer {
    [self.hideControlsTimer invalidate];
    self.hideControlsTimer = nil;

    [self.vlcProgressTimer invalidate];
    self.vlcProgressTimer = nil;

    [self.progressTimer invalidate];
    self.progressTimer = nil;

    VLCMediaPlayer *player = self.vlcPlayer;
    self.vlcPlayer = nil;

    if (player) {
        player.delegate = nil;
        player.drawable = nil;
        [player stop];
    }

    self.videoView = nil;
    self.touchOverlayView = nil;
    self.topBar = nil;
    self.bottomBar = nil;
    self.timeSlider = nil;
    self.playPauseButton = nil;
    self.audioButton = nil;
    self.subtitlesButton = nil;
    self.aspectButton = nil;
    self.elapsedLabel = nil;
    self.remainingLabel = nil;
    self.titleLabel = nil;
}

#pragma mark - VLCMediaPlayerDelegate

- (void)mediaPlayerStateChanged:(NSNotification *)notification {
    VLCMediaPlayer *player = self.vlcPlayer;
    if (!player) return;

    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.vlcPlayer != player) return;

        if (player.state == VLCMediaPlayerStatePlaying) {
            [self startProgressTimer];
        } else if (player.state == VLCMediaPlayerStateError) {
            UIViewController *vc = self.playerContainerVC;
            [self stopVLCPlayer];

            if (vc.presentingViewController) {
                [vc dismissViewControllerAnimated:YES completion:^{
                    self.playerContainerVC = nil;
                    [self showPlaybackErrorAlert];
                }];
            } else {
                self.playerContainerVC = nil;
                [self showPlaybackErrorAlert];
            }
        }
    });
}

- (void)showPlaybackErrorAlert {
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:@"Error de reproducción"
                                            message:@"VLC no pudo reproducir este stream."
                                     preferredStyle:UIAlertControllerStyleAlert];

    [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                                              style:UIAlertActionStyleDefault
                                            handler:nil]];

    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Subtítulos externos (VLC)

- (void)nvAlert:(NSString *)msg {
    UIViewController *host = self.playerContainerVC ?: self;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Subtítulos"
                                                               message:msg
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [host presentViewController:a animated:YES completion:nil];
}

- (void)pickExternalSubtitleForVLC {
    [NVSubtitles fetchForType:self.type itemID:self.itemID completion:^(NSArray *subs) {
        if (subs.count == 0) {
            [self nvAlert:@"Ningún addon de subtítulos tiene resultados para este título."];
            return;
        }
        NVSubtitlePickerViewController *p = [[NVSubtitlePickerViewController alloc]
                                             initWithSubtitles:subs];
        p.onPick = ^(NSDictionary *sub) {
            if (!sub) return;
            [NVSubtitles downloadURL:sub[@"url"] completion:^(NSData *data, NSString *path, NSError *err) {
                if (!path) {
                    [self nvAlert:err ? err.localizedDescription : @"No se pudo descargar el subtítulo."];
                    return;
                }
                SEL sel = NSSelectorFromString(@"openVideoSubTitlesFromFile:");
                if (self.vlcPlayer && [self.vlcPlayer respondsToSelector:sel]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                    [self.vlcPlayer performSelector:sel withObject:path];
#pragma clang diagnostic pop
                } else {
                    [self nvAlert:@"Esta versión de MobileVLCKit no permite cargar subtítulos externos."];
                }
            }];
        };
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:p];
        nav.modalPresentationStyle = UIModalPresentationFormSheet;
        [(self.playerContainerVC ?: self) presentViewController:nav animated:YES completion:nil];
    }];
}

@end
