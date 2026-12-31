#import "NVAVPlayerViewController.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <QuartzCore/QuartzCore.h>
#import "NVSubtitles.h"
#import "NVSubtitlePickerViewController.h"
#import "NVSubtitleRenderer.h"

static void *NVStatusContext = &NVStatusContext;
static const NSTimeInterval kStartTimeout = 40.0;

@interface NVAVPlayerViewController ()
@property (nonatomic, strong) NSURL *mediaURL;
@property (nonatomic, strong) AVPlayerItem *observedItem;
@property (nonatomic, strong) AVMediaSelectionGroup *audioGroup;
@property (nonatomic, strong) AVMediaSelectionGroup *subGroup;
@property (nonatomic, strong) UIButton *audioButton;
@property (nonatomic, strong) UIButton *subsButton;
@property (nonatomic, strong) UIButton *extButton;
@property (nonatomic, strong) UILabel *subLabel;
@property (nonatomic, strong) NSArray *extSubs;
@property (nonatomic, strong) NSArray *cues;
@property (nonatomic, copy) NSString *currentSubText;
@property (nonatomic, strong) id timeObserver;
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) BOOL didPlay;
@property (nonatomic, assign) BOOL failureReported;
@property (nonatomic, strong) id progressObserver;
@property (nonatomic, strong) AVURLAsset *asset;
@property (nonatomic, assign) BOOL burnedIn;
@end

@implementation NVAVPlayerViewController

- (instancetype)initWithURL:(NSURL *)url {
    if ((self = [super init])) { _mediaURL = url; }
    return self;
}

- (void)dealloc { [self shutdown]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];

    // Sin esto el audio se silencia con el interruptor de silencio del iPad
    [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:nil];
    [[AVAudioSession sharedInstance] setActive:YES error:nil];

    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:self.mediaURL options:nil];
        self.asset = asset;
    AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:asset];
    self.player = [AVPlayer playerWithPlayerItem:item];

    [item addObserver:self forKeyPath:@"status" options:0 context:NVStatusContext];
    self.observedItem = item;

    [self buildSubtitleLabel];
    [self buildTrackButtons];
    if (self.localSubtitles.count) {
        self.extSubs = self.localSubtitles;
        [self updateExtButton];
    }
    [self performSelector:@selector(startTimedOut) withObject:nil afterDelay:kStartTimeout];

    if (self.subtitleType.length && self.subtitleItemID.length) {
        [NVSubtitles fetchForType:self.subtitleType itemID:self.subtitleItemID
                       completion:^(NSArray *subs) {
            self.extSubs = subs;
            [self updateExtButton];
        }];
    }
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    // La reproducción empieza en itemReady, para poder reanudar antes.
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (self.isBeingDismissed || self.isMovingFromParentViewController) {
        [self shutdown];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = self.view.bounds.size.width;
    self.subsButton.frame = CGRectMake(w - 132, 76, 120, 34);
    self.audioButton.frame = CGRectMake(w - 132 - 108, 76, 100, 34);
    self.extButton.frame = CGRectMake(w - 172, 116, 160, 34);
    [self layoutSubtitleLabel];
    [self.view bringSubviewToFront:self.subLabel];
    [self.view bringSubviewToFront:self.audioButton];
    [self.view bringSubviewToFront:self.subsButton];
    [self.view bringSubviewToFront:self.extButton];
}

#pragma mark - Estado

- (void)shutdown {
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(startTimedOut)
                                               object:nil];
    if (self.started && self.player) [self reportProgress];
    [self removeTimeObserver];
    if (self.progressObserver) {
        @try { [self.player removeTimeObserver:self.progressObserver]; }
        @catch (NSException *e) {}
        self.progressObserver = nil;
    }
    if (self.observedItem) {
        @try { [self.observedItem removeObserver:self forKeyPath:@"status" context:NVStatusContext]; }
        @catch (NSException *e) {}
        self.observedItem = nil;
    }
    [self.player pause];
}

- (void)reportFailure:(NSError *)error {
    if (self.failureReported) return;
    self.failureReported = YES;
    [self shutdown];
    if (self.onFailure) self.onFailure(error);
}

- (NSString *)diagnostics {
    AVPlayerItem *item = self.player.currentItem;
    NSMutableString *s = [NSMutableString string];
    [s appendFormat:@"Host: %@ (%@)\n", self.mediaURL.host ?: @"?", self.mediaURL.scheme ?: @"?"];
    [s appendFormat:@"Estado ítem/player: %ld / %ld\n", (long)item.status, (long)self.player.status];

    NSArray *errs = item.errorLog.events;
    if (errs.count == 0) {
        [s appendString:@"Log de errores: vacío\n"];
    }
    for (AVPlayerItemErrorLogEvent *ev in errs) {
        NSString *h = [NSURL URLWithString:ev.URI ?: @""].host ?: @"?";
        [s appendFormat:@"Error: %@ %ld en %@ %@\n", ev.errorDomain ?: @"", (long)ev.errorStatusCode,
                        h, ev.errorComment ?: @""];
    }

    NSArray *acc = item.accessLog.events;
    if (acc.count == 0) {
        [s appendString:@"Log de accesos: vacío (no llegó a descargar nada)\n"];
    } else {
        AVPlayerItemAccessLogEvent *last = acc.lastObject;
        [s appendFormat:@"Accesos: %lu, peticiones: %ld, bytes: %lld\n",
            (unsigned long)acc.count, (long)last.numberOfMediaRequests, last.numberOfBytesTransferred];
    }
    return s;
}

- (void)startTimedOut {
    if (self.started) return;
    NSString *msg = [NSString stringWithFormat:@"AVPlayer no arrancó a tiempo.\n%@", [self diagnostics]];
    NSError *e = [NSError errorWithDomain:@"NVAV" code:1
                                 userInfo:@{NSLocalizedDescriptionKey: msg}];
    [self reportFailure:e];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
                        change:(NSDictionary *)change context:(void *)context {
    if (context != NVStatusContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    AVPlayerItem *item = (AVPlayerItem *)object;
    if (item.status == AVPlayerItemStatusReadyToPlay) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self itemReady]; });
    } else if (item.status == AVPlayerItemStatusFailed) {
        NSError *err = item.error;
        dispatch_async(dispatch_get_main_queue(), ^{
            NSError *under = err.userInfo[NSUnderlyingErrorKey];
            NSString *msg = [NSString stringWithFormat:@"%@\nSubyacente: %@ %ld\n%@",
                             err.localizedDescription,
                             under.domain ?: @"-", (long)under.code,
                             [self diagnostics]];
            NSError *detailed = [NSError errorWithDomain:err.domain
                                                    code:err.code
                                                userInfo:@{NSLocalizedDescriptionKey: msg}];
            [self reportFailure:detailed];
        });
    }
}

- (void)itemReady {
    if (self.started || self.failureReported) return;
    self.started = YES;
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(startTimedOut)
                                               object:nil];

    AVPlayerItem *item = self.player.currentItem;
    double dur = CMTimeGetSeconds(item.duration);
    BOOL canResume = self.startPosition > 5 && isfinite(dur) && dur > 0 && self.startPosition < dur * 0.95;
    if (canResume) {
        __weak NVAVPlayerViewController *weakSelf = self;
        [self.player seekToTime:CMTimeMakeWithSeconds(self.startPosition, 600)
              completionHandler:^(BOOL finished) { [weakSelf.player play]; }];
    } else {
        [self.player play];
    }
    [self installProgressObserver];

    AVAsset *asset = item.asset;
    if (!asset) return;
    NSString *key = @"availableMediaCharacteristicsWithMediaSelectionOptions";
    [asset loadValuesAsynchronouslyForKeys:@[key] completionHandler:^{
        dispatch_async(dispatch_get_main_queue(), ^{ [self refreshTracks]; });
    }];
}

- (void)installProgressObserver {
    if (self.progressObserver || !self.onProgress || !self.player) return;
    __weak NVAVPlayerViewController *weakSelf = self;
    self.progressObserver = [self.player addPeriodicTimeObserverForInterval:CMTimeMakeWithSeconds(3, 600)
                                                                      queue:dispatch_get_main_queue()
                                                                 usingBlock:^(CMTime time) {
        [weakSelf reportProgress];
    }];
}

- (void)reportProgress {
    if (!self.onProgress) return;
    double pos = CMTimeGetSeconds(self.player.currentTime);
    double dur = CMTimeGetSeconds(self.player.currentItem.duration);
    if (!isfinite(pos) || !isfinite(dur) || dur <= 0 || pos < 0) return;
    self.onProgress(pos, dur);
}


#pragma mark - Pistas internas (audio y subtítulos)

- (NSArray *)playableOptionsIn:(AVMediaSelectionGroup *)group {
    if (!group) return @[];
    return [AVMediaSelectionGroup playableMediaSelectionOptionsFromArray:group.options];
}

- (void)refreshTracks {
    AVAsset *asset = self.player.currentItem.asset;
    if (!asset) return;

    self.audioGroup = [asset mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicAudible];
    self.subGroup = [asset mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicLegible];

    NSUInteger na = [self playableOptionsIn:self.audioGroup].count;
    NSUInteger ns = [self playableOptionsIn:self.subGroup].count;
    NSLog(@"[NV] pistas AV: %lu audio, %lu subtítulos", (unsigned long)na, (unsigned long)ns);

    self.audioButton.hidden = (na < 2);
    self.subsButton.hidden = (ns < 1);
    [self.audioButton setTitle:[NSString stringWithFormat:@"Audio (%lu)", (unsigned long)na]
                      forState:UIControlStateNormal];
    [self.subsButton setTitle:[NSString stringWithFormat:@"Subtítulos (%lu)", (unsigned long)ns]
                     forState:UIControlStateNormal];
}

- (UIButton *)trackButtonWithAction:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [b setTitleColor:[UIColor grayColor] forState:UIControlStateDisabled];
    b.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    b.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.55];
    b.layer.cornerRadius = 6;
    b.hidden = YES;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    b.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [self.view addSubview:b];
    return b;
}

- (void)buildTrackButtons {
    self.audioButton = [self trackButtonWithAction:@selector(audioTapped)];
    self.subsButton = [self trackButtonWithAction:@selector(subsTapped)];
    self.extButton = [self trackButtonWithAction:@selector(extTapped)];
}

- (void)audioTapped {
    [self showSheetForGroup:self.audioGroup title:@"Pista de audio" allowOff:NO anchor:self.audioButton];
}

- (void)subsTapped {
    [self showSheetForGroup:self.subGroup title:@"Subtítulos" allowOff:YES anchor:self.subsButton];
}

- (void)showSheetForGroup:(AVMediaSelectionGroup *)group
                    title:(NSString *)title
                 allowOff:(BOOL)allowOff
                   anchor:(UIView *)anchor {
    AVPlayerItem *item = self.player.currentItem;
    if (!group || !item) return;

    NSArray *opts = [self playableOptionsIn:group];
    AVMediaSelectionOption *current = [item selectedMediaOptionInMediaSelectionGroup:group];

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    if (allowOff && group.allowsEmptySelection) {
        NSString *t = current ? @"Desactivar" : @"✓ Desactivados";
        [sheet addAction:[UIAlertAction actionWithTitle:t
                                                  style:UIAlertActionStyleDestructive
                                                handler:^(UIAlertAction *a) {
            [item selectMediaOption:nil inMediaSelectionGroup:group];
        }]];
    }
    for (AVMediaSelectionOption *o in opts) {
        NSString *name = o.displayName.length ? o.displayName : @"Pista";
        if (current && [o isEqual:current]) name = [@"✓ " stringByAppendingString:name];
        [sheet addAction:[UIAlertAction actionWithTitle:name
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *a) {
            [item selectMediaOption:o inMediaSelectionGroup:group];
            // Si elige una pista interna, quita el subtítulo externo
            if (group == self.subGroup) [self clearExternalSubtitles];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancelar"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];

    UIPopoverPresentationController *pop = sheet.popoverPresentationController;
    if (pop) {
        pop.sourceView = anchor ?: self.view;
        pop.sourceRect = anchor ? anchor.bounds : CGRectMake(CGRectGetMidX(self.view.bounds),
                                                             CGRectGetMidY(self.view.bounds), 1, 1);
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - Subtítulos externos

- (void)buildSubtitleLabel {
    UILabel *l = [[UILabel alloc] init];
    l.numberOfLines = 0;
    l.textAlignment = NSTextAlignmentCenter;
    l.textColor = [UIColor whiteColor];
    l.font = [UIFont boldSystemFontOfSize:22];
    l.shadowColor = [UIColor blackColor];
    l.shadowOffset = CGSizeMake(1, 1);
    l.userInteractionEnabled = NO;
    l.hidden = YES;
    [self.view addSubview:l];
    self.subLabel = l;
}

- (void)layoutSubtitleLabel {
    CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
    CGFloat lw = w - 80;
    CGSize sz = [self.subLabel sizeThatFits:CGSizeMake(lw, CGFLOAT_MAX)];
    self.subLabel.frame = CGRectMake(40, h - 90 - sz.height, lw, sz.height);
}

- (void)updateExtButton {
    self.extButton.hidden = (self.extSubs.count == 0);
    self.extButton.enabled = YES;
    NSString *t = self.cues.count > 0
        ? @"Subs externos ✓"
        : [NSString stringWithFormat:@"Subs externos (%lu)", (unsigned long)self.extSubs.count];
    [self.extButton setTitle:t forState:UIControlStateNormal];
}

- (void)showMessage:(NSString *)msg {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Subtítulos"
                                                               message:msg
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)extTapped {
    if (self.extSubs.count == 0) return;
    NVSubtitlePickerViewController *p = [[NVSubtitlePickerViewController alloc]
                                         initWithSubtitles:self.extSubs];
    __weak NVAVPlayerViewController *weakSelf = self;
    p.onPick = ^(NSDictionary *sub) { [weakSelf loadExternalSubtitle:sub]; };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:p];
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)clearExternalSubtitles {
    if (self.burnedIn) {
        self.player.currentItem.videoComposition = nil;
        self.burnedIn = NO;
    }
    self.cues = nil;
    self.currentSubText = nil;
    self.subLabel.text = nil;
    self.subLabel.hidden = YES;
    [self removeTimeObserver];
    [self updateExtButton];
}

- (void)loadExternalSubtitle:(NSDictionary *)sub {
    if (!sub) { [self clearExternalSubtitles]; return; }

    NSString *fmt = sub[@"fmt"];
    if ([@[@"ass", @"ssa", @"sub", @"idx"] containsObject:fmt]) {
        [self showMessage:[NSString stringWithFormat:
            @"El formato %@ no se puede mostrar con AVPlayer. Elige un SRT/VTT, o reproduce este stream con VLC.",
            [fmt uppercaseString]]];
        return;
    }

    // Subtítulo descargado con el vídeo: se lee del disco, sin red
    if (sub[@"path"]) {
        NSData *data = [NSData dataWithContentsOfFile:sub[@"path"]];
        [self applySubtitleData:data error:nil];
        return;
    }

    [self.extButton setTitle:@"Descargando…" forState:UIControlStateNormal];
    self.extButton.enabled = NO;
    [NVSubtitles downloadURL:sub[@"url"] completion:^(NSData *data, NSString *path, NSError *err) {
        [self applySubtitleData:data error:err];
    }];
}

- (void)applySubtitleData:(NSData *)data error:(NSError *)err {
    NSArray *cues = data ? [NVSubtitles parseCuesFromData:data] : nil;
    if (cues.count == 0) {
        [self updateExtButton];
        [self showMessage:err ? err.localizedDescription
                              : @"No se pudieron leer los subtítulos (formato no soportado)."];
        return;
    }
    // Desactiva los subtítulos internos para no superponerlos
    AVPlayerItem *item = self.player.currentItem;
    if (item && self.subGroup && self.subGroup.allowsEmptySelection) {
        [item selectMediaOption:nil inMediaSelectionGroup:self.subGroup];
    }
    self.cues = cues;
    self.currentSubText = nil;
    [self installTimeObserver];   // respaldo mientras se activa el burn-in
    [self updateExtButton];
    [self enableBurnedSubtitlesForCues:cues];
}

#pragma mark - Subtítulos dentro del video (iOS 9+)

- (void)enableBurnedSubtitlesForCues:(NSArray *)cues {
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 90000
    NSLog(@"[NV] burn-in: inicio, cues=%lu", (unsigned long)cues.count);

    if (![AVVideoComposition respondsToSelector:
          @selector(videoCompositionWithAsset:applyingCIFiltersWithHandler:)]) {
        NSLog(@"[NV] burn-in: AVVideoComposition no disponible (iOS < 9)");
        return;
    }
    AVURLAsset *asset = self.asset;
    if (!asset) {
        NSLog(@"[NV] burn-in: self.asset es nil");
        return;
    }

    NSArray *snapshot = [cues copy];
    __weak NVAVPlayerViewController *weakSelf = self;

    [asset loadValuesAsynchronouslyForKeys:@[@"tracks"] completionHandler:^{
        dispatch_async(dispatch_get_main_queue(), ^{
            NVAVPlayerViewController *s = weakSelf;
            if (!s) { NSLog(@"[NV] burn-in: controlador liberado"); return; }
            if (s.cues != cues) {
                NSLog(@"[NV] burn-in: los cues cambiaron mientras cargaba");
                return;
            }

            NSError *err = nil;
            AVKeyValueStatus st = [asset statusOfValueForKey:@"tracks" error:&err];
            NSLog(@"[NV] burn-in: status de tracks=%ld error=%@", (long)st, err);
            if (st != AVKeyValueStatusLoaded) return;

                        AVPlayerItem *item = s.player.currentItem;
            NSLog(@"[NV] burn-in: url=%@ pistas=%lu itemTracks=%lu",
                  asset.URL,
                  (unsigned long)asset.tracks.count,
                  (unsigned long)item.tracks.count);

            if (asset.tracks.count == 0 || !item) {
                // Sin pistas no hay burn-in: se mantiene el label de respaldo visible
                NSLog(@"[NV] burn-in: no disponible para este stream, se usa el label");
                s.burnedIn = NO;
                return;
            }

            item.videoComposition = [AVVideoComposition videoCompositionWithAsset:asset
                applyingCIFiltersWithHandler:^(AVAsynchronousCIImageFilteringRequest *request) {
                    static BOOL logged = NO;
                    if (!logged) {
                        logged = YES;
                        NSLog(@"[NV] burn-in: el handler corre, extent=%@",
                              NSStringFromCGRect(request.sourceImage.extent));
                    }
                    CIImage *frame = request.sourceImage;
                    double t = CMTimeGetSeconds(request.compositionTime);
                    NSString *text = [NVSubtitles textAtTime:t cues:snapshot];
                    CIImage *sub = [NVSubtitleRenderer imageForText:text frameSize:frame.extent.size];
                    CIImage *out = sub ? [sub imageByCompositingOverImage:frame] : frame;
                    [request finishWithImage:out context:nil];
                }];

            s.burnedIn = YES;
            [s removeTimeObserver];
            s.subLabel.hidden = YES;
            NSLog(@"[NV] burn-in: activo");
        });
    }];
#else
    NSLog(@"[NV] burn-in: compilado sin soporte iOS 9");
#endif
}

- (void)installTimeObserver {
    if (self.timeObserver || !self.player) return;
    __weak NVAVPlayerViewController *weakSelf = self;
    self.timeObserver = [self.player addPeriodicTimeObserverForInterval:CMTimeMakeWithSeconds(0.25, 600)
                                                                  queue:dispatch_get_main_queue()
                                                             usingBlock:^(CMTime time) {
        [weakSelf updateSubtitleAtTime:CMTimeGetSeconds(time)];
    }];
}

- (void)removeTimeObserver {
    if (self.timeObserver) {
        @try { [self.player removeTimeObserver:self.timeObserver]; }
        @catch (NSException *e) {}
        self.timeObserver = nil;
    }
}

- (void)updateSubtitleAtTime:(double)t {
    NSString *text = self.cues.count ? [NVSubtitles textAtTime:t cues:self.cues] : nil;
    if ((text == nil && self.currentSubText == nil) || [text isEqualToString:self.currentSubText]) return;
    self.currentSubText = text;
    self.subLabel.text = text;
    self.subLabel.hidden = (text.length == 0);
    [self layoutSubtitleLabel];
}

@end
