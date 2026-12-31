// NVVLCPlayerViewController.m
#import "NVVLCPlayerViewController.h"
#import <MobileVLCKit/MobileVLCKit.h>
#import <QuartzCore/QuartzCore.h>
#import "NVHistoryStore.h"
#import "NVSubtitles.h"
#import "NVSubtitlePickerViewController.h"

static const NSTimeInterval kHideControlsDelay = 4.0;

@interface NVVLCGradientView : UIView
@end

@implementation NVVLCGradientView
+ (Class)layerClass { return [CAGradientLayer class]; }
@end

static UIView *NVVLCGradientBar(CGRect frame, BOOL darkAtTop) {
    NVVLCGradientView *v = [[NVVLCGradientView alloc] initWithFrame:frame];
    UIColor *dark = [UIColor colorWithWhite:0.0 alpha:0.8];
    UIColor *clear = [UIColor clearColor];
    CAGradientLayer *g = (CAGradientLayer *)v.layer;
    g.colors = darkAtTop ? @[(id)dark.CGColor, (id)clear.CGColor]
                         : @[(id)clear.CGColor, (id)dark.CGColor];
    return v;
}

@interface NVVLCPlayerViewController () <VLCMediaPlayerDelegate>
@property (nonatomic, strong) NSURL *mediaURL;
@property (nonatomic, copy) NSString *titleText;
@property (nonatomic, strong) VLCMediaPlayer *player;
@property (nonatomic, strong) UIView *videoView;
@property (nonatomic, strong) UIView *topBar;
@property (nonatomic, strong) UIView *bottomBar;
@property (nonatomic, strong) UIButton *playPauseButton;
@property (nonatomic, strong) UIButton *audioButton;
@property (nonatomic, strong) UIButton *subtitlesButton;
@property (nonatomic, strong) UIButton *aspectButton;
@property (nonatomic, strong) UISlider *timeSlider;
@property (nonatomic, strong) UILabel *elapsedLabel;
@property (nonatomic, strong) UILabel *remainingLabel;
@property (nonatomic, strong) NSTimer *uiTimer;
@property (nonatomic, strong) NSTimer *hideTimer;
@property (nonatomic, assign) BOOL controlsVisible;
@property (nonatomic, assign) BOOL isSeeking;
@property (nonatomic, assign) BOOL resumeApplied;
@property (nonatomic, assign) BOOL playStarted;
@property (nonatomic, assign) BOOL closing;
@property (nonatomic, assign) double resumePosition;
@property (nonatomic, assign) NSInteger aspectIndex;
@property (nonatomic, assign) NSInteger ticks;
@property (nonatomic, copy) NSArray *extSubs;
@property (nonatomic, assign) NSInteger stalledTicks;
@property (nonatomic, assign) int64_t lastTimeMs;
@end

@implementation NVVLCPlayerViewController

- (instancetype)initWithURL:(NSURL *)url title:(NSString *)title {
    if ((self = [super init])) {
        _mediaURL = url;
        _titleText = [title copy];
        self.modalPresentationStyle = UIModalPresentationFullScreen;
    }
    return self;
}

#pragma mark - Ciclo de vida

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];

    self.resumePosition = self.itemID.length
        ? [[NVHistoryStore shared] resumePositionForItemID:self.itemID] : 0;
    self.resumeApplied = (self.resumePosition <= 0);
    self.controlsVisible = YES;

    UIView *video = [[UIView alloc] initWithFrame:self.view.bounds];
    video.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    video.backgroundColor = [UIColor blackColor];
    [self.view addSubview:video];
    self.videoView = video;

    // Capa de toques encima del vídeo y debajo de los controles.
    // El gesto va aquí y no en self.view porque la vista de VLC puede consumir los toques.
    UIView *touchLayer = [[UIView alloc] initWithFrame:self.view.bounds];
    touchLayer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    touchLayer.backgroundColor = [UIColor clearColor];
    UITapGestureRecognizer *tap =
        [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap)];
    [touchLayer addGestureRecognizer:tap];
    [self.view addSubview:touchLayer];

    VLCMediaPlayer *p = [[VLCMediaPlayer alloc] init];
    p.drawable = video;
    p.delegate = self;
    VLCMedia *media = [VLCMedia mediaWithURL:self.mediaURL];
    [media addOptions:@{ @"network-caching": @3000, @"live-caching": @3000 }];
    p.media = media;
    self.player = p;

    [self buildControls];

    self.uiTimer = [NSTimer scheduledTimerWithTimeInterval:0.5 target:self
                                                  selector:@selector(tick)
                                                  userInfo:nil repeats:YES];
    [self loadSubtitles];
    [self resetHideTimer];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.playStarted && !self.closing && self.player) {
        self.playStarted = YES;
        [self.player play];
    }
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (self.isBeingDismissed) [self shutdown];
}

// Para la reproducción, guarda la posición y libera los timers. Es seguro llamarlo varias veces.
- (void)shutdown {
    if (self.closing) return;
    self.closing = YES;

    [self.uiTimer invalidate];
    self.uiTimer = nil;
    [self.hideTimer invalidate];
    self.hideTimer = nil;

    VLCMediaPlayer *p = self.player;
    self.player = nil;
    if (!p) return;

    double dur = [[[p media] length] intValue] / 1000.0;
    double pos = [[p time] intValue] / 1000.0;
    if (self.itemID.length && self.resumeApplied && dur > 0) {
        [[NVHistoryStore shared] updatePosition:pos duration:dur forItemID:self.itemID];
    }
    p.delegate = nil;
    p.drawable = nil;
    [p stop];
}

- (void)closeTapped {
    [self shutdown];
    [self dismissViewControllerAnimated:YES completion:nil];
}

// Cierra el reproductor y muestra el error en la pantalla que lo abrió
- (void)failWithMessage:(NSString *)msg {
    if (self.closing) return;
    [self shutdown];
    UIViewController *host = self.presentingViewController ?: self;
    void (^handler)(NSString *) = self.onFailure;
    [self dismissViewControllerAnimated:YES completion:^{
        if (handler) {
            handler(msg);
        } else {
            [self showAlertFrom:host message:msg];
        }
    }];
}

- (void)showAlertFrom:(UIViewController *)host message:(NSString *)msg {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Error de reproducción"
                                                               message:msg
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [host presentViewController:a animated:YES completion:nil];
}

- (void)showAlert:(NSString *)msg {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Subtítulos"
                                                               message:msg
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark - Progreso

- (void)tick {
    [self updateUI];
    if (!self.player || self.closing) return;

    // Detección de bloqueo: en "playing" el tiempo debe avanzar.
    // Si no avanza durante ~8 s, VLC no está reproduciendo aunque no notifique error.
    int64_t nowMs = [[self.player time] intValue];
    if (self.player.isPlaying && nowMs == self.lastTimeMs) {
        self.stalledTicks++;
    } else {
        self.stalledTicks = 0;
    }
    self.lastTimeMs = nowMs;

    if (self.stalledTicks >= 16) {   // 16 ticks de 0.5 s = 8 s
        NSLog(@"[NVVLC] bloqueado: el tiempo no avanza en 8 s");
        [self failWithMessage:@"VLC se quedó sin reproducir el vídeo (el tiempo no avanza)."];
        return;
    }

    if (!self.player.isPlaying) return;

    double dur = [[[self.player media] length] intValue] / 1000.0;
    double pos = nowMs / 1000.0;
    if (dur <= 0) return;

    if (!self.resumeApplied) {
        self.resumeApplied = YES;
        if (self.resumePosition < dur * 0.95 && self.player.isSeekable) {
            self.player.position = (float)(self.resumePosition / dur);
        }
        return;
    }

    self.ticks++;
    if (self.ticks % 4 == 0 && self.itemID.length) {
        [[NVHistoryStore shared] updatePosition:pos duration:dur forItemID:self.itemID];
    }
}

- (void)updateUI {
    if (!self.player) return;

    float position = self.player.position;
    if (!self.isSeeking && isfinite(position) && position >= 0.0f && position <= 1.0f) {
        self.timeSlider.value = position;
    }

    double dur = [[[self.player media] length] intValue] / 1000.0;
    double pos = [[self.player time] intValue] / 1000.0;
    self.elapsedLabel.text = [NVHistoryStore clock:pos];
    self.remainingLabel.text = dur > 0
        ? [@"-" stringByAppendingString:[NVHistoryStore clock:MAX(dur - pos, 0)]]
        : @"--:--";
    [self.playPauseButton setTitle:(self.player.isPlaying ? @"❚❚" : @"▶")
                          forState:UIControlStateNormal];
}

#pragma mark - Controles

- (void)buildControls {
    UIView *view = self.view;
    CGFloat width = CGRectGetWidth(view.bounds);
    CGFloat height = CGRectGetHeight(view.bounds);
    UIColor *vlcOrange = [UIColor colorWithRed:1.0 green:0.5 blue:0.0 alpha:1.0];

    // Barra superior
    self.topBar = NVVLCGradientBar(CGRectMake(0, 0, width, 80), YES);
    self.topBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [view addSubview:self.topBar];

    [self.topBar addSubview:[self buttonWithTitle:@"Cerrar"
                                            frame:CGRectMake(12, 30, 72, 34)
                                           action:@selector(closeTapped)]];

    UILabel *badge = [[UILabel alloc] initWithFrame:CGRectMake(92, 36, 46, 22)];
    badge.text = @"VLC";
    badge.textAlignment = NSTextAlignmentCenter;
    badge.font = [UIFont boldSystemFontOfSize:12.0];
    badge.textColor = [UIColor blackColor];
    badge.backgroundColor = vlcOrange;
    badge.layer.cornerRadius = 5.0;
    badge.clipsToBounds = YES;
    [self.topBar addSubview:badge];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(146, 30, MAX((CGFloat)0, width - 446), 34)];
    title.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    title.text = self.titleText;
    title.textColor = [UIColor whiteColor];
    title.font = [UIFont boldSystemFontOfSize:15.0];
    title.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.topBar addSubview:title];

    self.subtitlesButton = [self buttonWithTitle:@"Subtítulos"
                                           frame:CGRectMake(width - 262, 30, 92, 34)
                                          action:@selector(subtitlesTapped)];
    self.subtitlesButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [self.topBar addSubview:self.subtitlesButton];

    self.audioButton = [self buttonWithTitle:@"Audio"
                                       frame:CGRectMake(width - 164, 30, 70, 34)
                                      action:@selector(audioTapped)];
    self.audioButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [self.topBar addSubview:self.audioButton];

    self.aspectButton = [self buttonWithTitle:@"Aspecto"
                                        frame:CGRectMake(width - 86, 30, 78, 34)
                                       action:@selector(toggleAspectTapped)];
    self.aspectButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [self.topBar addSubview:self.aspectButton];

    // Barra inferior
    self.bottomBar = NVVLCGradientBar(CGRectMake(0, height - 72, width, 72), NO);
    self.bottomBar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    [view addSubview:self.bottomBar];

    self.elapsedLabel = [self timeLabelWithFrame:CGRectMake(14, 30, 64, 22) alignment:NSTextAlignmentLeft];
    self.elapsedLabel.autoresizingMask = UIViewAutoresizingFlexibleRightMargin;
    [self.bottomBar addSubview:self.elapsedLabel];

    self.timeSlider = [[UISlider alloc] initWithFrame:CGRectMake(84, 28, width - 168, 30)];
    self.timeSlider.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.timeSlider.minimumValue = 0.0f;
    self.timeSlider.maximumValue = 1.0f;
    self.timeSlider.minimumTrackTintColor = vlcOrange;
    self.timeSlider.maximumTrackTintColor = [UIColor colorWithWhite:1.0 alpha:0.3];
    [self.timeSlider addTarget:self action:@selector(sliderTouchDown:)
              forControlEvents:UIControlEventTouchDown];
    [self.timeSlider addTarget:self action:@selector(sliderChanged:)
              forControlEvents:UIControlEventValueChanged];
    [self.timeSlider addTarget:self action:@selector(sliderTouchUp:)
              forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside |
                               UIControlEventTouchCancel];
    [self.bottomBar addSubview:self.timeSlider];

    self.remainingLabel = [self timeLabelWithFrame:CGRectMake(width - 78, 30, 64, 22)
                                         alignment:NSTextAlignmentRight];
    self.remainingLabel.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [self.bottomBar addSubview:self.remainingLabel];

    // Botón central de reproducir/pausa
    self.playPauseButton = [self buttonWithTitle:@"❚❚"
                                           frame:CGRectMake((width - 76) / 2.0, (height - 76) / 2.0, 76, 76)
                                          action:@selector(playPauseTapped)];
    self.playPauseButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
                                            UIViewAutoresizingFlexibleRightMargin |
                                            UIViewAutoresizingFlexibleTopMargin |
                                            UIViewAutoresizingFlexibleBottomMargin;
    self.playPauseButton.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.45];
    self.playPauseButton.layer.cornerRadius = 38.0;
    self.playPauseButton.titleLabel.font = [UIFont systemFontOfSize:28.0];
    [view addSubview:self.playPauseButton];
}

- (UIButton *)buttonWithTitle:(NSString *)title frame:(CGRect)frame action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = frame;
    b.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.15];
    b.layer.cornerRadius = 8.0;
    b.clipsToBounds = YES;
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:14.0];
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (UILabel *)timeLabelWithFrame:(CGRect)frame alignment:(NSTextAlignment)alignment {
    UILabel *l = [[UILabel alloc] initWithFrame:frame];
    l.textColor = [UIColor whiteColor];
    l.font = [UIFont systemFontOfSize:13.0];
    l.textAlignment = alignment;
    l.text = @"0:00";
    return l;
}

- (void)handleTap {
    [self applyControlsVisible:!self.controlsVisible];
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
        [self.hideTimer invalidate];
        self.hideTimer = nil;
    }
}

- (void)hideControls {
    if (self.controlsVisible) [self applyControlsVisible:NO];
}

- (void)resetHideTimer {
    [self.hideTimer invalidate];
    self.hideTimer = [NSTimer scheduledTimerWithTimeInterval:kHideControlsDelay target:self
                                                    selector:@selector(hideControls)
                                                    userInfo:nil repeats:NO];
}

- (void)playPauseTapped {
    [self resetHideTimer];
    if (!self.player) return;
    if (self.player.isPlaying) {
        [self.player pause];
    } else {
        [self.player play];
    }
    [self updateUI];
}

- (void)toggleAspectTapped {
    [self resetHideTimer];
    if (!self.player) return;

    self.aspectIndex = (self.aspectIndex + 1) % 3;
    switch (self.aspectIndex) {
        case 0:
            self.player.videoAspectRatio = NULL;
            [self.aspectButton setTitle:@"Aspecto" forState:UIControlStateNormal];
            break;
        case 1:
            self.player.videoAspectRatio = "16:9";
            [self.aspectButton setTitle:@"16:9" forState:UIControlStateNormal];
            break;
        default:
            self.player.videoAspectRatio = "4:3";
            [self.aspectButton setTitle:@"4:3" forState:UIControlStateNormal];
            break;
    }
}

- (void)sliderTouchDown:(UISlider *)sender {
    self.isSeeking = YES;
    [self resetHideTimer];
}

- (void)sliderChanged:(UISlider *)sender {
    [self resetHideTimer];
    if (!self.player) return;
    self.player.position = sender.value;
    double dur = [[[self.player media] length] intValue] / 1000.0;
    self.elapsedLabel.text = [NVHistoryStore clock:sender.value * dur];
}

- (void)sliderTouchUp:(UISlider *)sender {
    self.isSeeking = NO;
    [self resetHideTimer];
}

#pragma mark - Pistas de audio y subtítulos del vídeo

- (NSArray *)playerArrayForSelector:(NSString *)selectorName {
    SEL selector = NSSelectorFromString(selectorName);
    if (!self.player || ![self.player respondsToSelector:selector]) return nil;

    IMP imp = [self.player methodForSelector:selector];
    id (*function)(id, SEL) = (void *)imp;
    id value = function(self.player, selector);
    return [value isKindOfClass:[NSArray class]] ? value : nil;
}

- (void)setPlayerInteger:(NSInteger)value forKey:(NSString *)key {
    @try {
        [self.player setValue:@(value) forKey:key];
    } @catch (NSException *exception) {
        NSLog(@"[NVVLC] MobileVLCKit no expone %@: %@", key, exception);
    }
}

- (void)showTrackSheetWithTitle:(NSString *)title
                          names:(NSArray *)names
                        indexes:(NSArray *)indexes
                     currentKey:(NSString *)currentKey
                       offTitle:(NSString *)offTitle
                         offKey:(NSString *)offKey
                         anchor:(UIView *)anchor {
    if (!self.player) return;

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title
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
        popover.sourceView = anchor ?: self.view;
        popover.sourceRect = anchor ? anchor.bounds
            : CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
        popover.permittedArrowDirections = anchor ? UIPopoverArrowDirectionAny : 0;
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)audioTapped {
    [self resetHideTimer];
    [self showTrackSheetWithTitle:@"Pista de audio"
                            names:[self playerArrayForSelector:@"audioTrackNames"]
                          indexes:[self playerArrayForSelector:@"audioTrackIndexes"]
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
                                names:[self playerArrayForSelector:@"videoSubtitlesNames"]
                              indexes:[self playerArrayForSelector:@"videoSubtitlesIndexes"]
                           currentKey:@"currentVideoSubTitleIndex"
                             offTitle:@"Desactivar subtítulos"
                               offKey:@"currentVideoSubTitleIndex"
                               anchor:self.subtitlesButton];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Subtítulos externos…"
                                             style:UIAlertActionStyleDefault
                                           handler:^(UIAlertAction *a) {
        [self pickExternalSubtitle];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Cancelar"
                                             style:UIAlertActionStyleCancel
                                           handler:nil]];

    UIPopoverPresentationController *pop = menu.popoverPresentationController;
    if (pop) {
        pop.sourceView = self.subtitlesButton ?: self.view;
        pop.sourceRect = self.subtitlesButton ? self.subtitlesButton.bounds
            : CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    }
    [self presentViewController:menu animated:YES completion:nil];
}

#pragma mark - Subtítulos externos

// Prioridad: subtítulos descargados con el vídeo. Si no hay, se buscan en los addons.
- (void)loadSubtitles {
    if (self.localSubtitles.count) {
        self.extSubs = self.localSubtitles;
        return;
    }
    if (self.subtitleType.length && self.subtitleItemID.length) {
        [NVSubtitles fetchForType:self.subtitleType itemID:self.subtitleItemID
                       completion:^(NSArray *subs) {
            if (!self.closing) self.extSubs = subs;
        }];
    }
}

- (void)pickExternalSubtitle {
    if (self.extSubs.count == 0) {
        [self showAlert:@"No hay subtítulos externos disponibles para este título."];
        return;
    }
    NVSubtitlePickerViewController *p = [[NVSubtitlePickerViewController alloc]
                                         initWithSubtitles:self.extSubs];
    __weak NVVLCPlayerViewController *weakSelf = self;
    p.onPick = ^(NSDictionary *sub) { [weakSelf loadExternalSubtitle:sub]; };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:p];
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)loadExternalSubtitle:(NSDictionary *)sub {
    if (self.closing || !self.player) return;

    // nil = "Quitar": desactiva la pista externa
    if (!sub) {
        [self setPlayerInteger:-1 forKey:@"currentVideoSubTitleIndex"];
        return;
    }

    // Subtítulo descargado: ya está en disco
    NSString *localPath = sub[@"path"];
    if (localPath) {
        [self openSubtitlePath:localPath];
        return;
    }

    [NVSubtitles downloadURL:sub[@"url"] completion:^(NSData *data, NSString *path, NSError *err) {
        if (!path) {
            [self showAlert:err ? err.localizedDescription : @"No se pudo descargar el subtítulo."];
            return;
        }
        [self openSubtitlePath:path];
    }];
}

- (void)openSubtitlePath:(NSString *)path {
    SEL sel = NSSelectorFromString(@"openVideoSubTitlesFromFile:");
    if (!self.player || ![self.player respondsToSelector:sel]) {
        [self showAlert:@"Esta versión de MobileVLCKit no permite cargar subtítulos externos."];
        return;
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    [self.player performSelector:sel withObject:path];
#pragma clang diagnostic pop
}

#pragma mark - VLCMediaPlayerDelegate

- (void)mediaPlayerStateChanged:(NSNotification *)notification {
    VLCMediaPlayer *p = self.player;
    if (!p) return;
    NSLog(@"[NVVLC] estado=%ld", (long)p.state);

    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.player != p || self.closing) return;
        if (p.state == VLCMediaPlayerStateError) {
            [self failWithMessage:@"VLC no pudo reproducir este archivo o stream."];
        } else if (p.state == VLCMediaPlayerStateStopped && self.lastTimeMs == 0) {
            [self failWithMessage:@"VLC se detuvo sin reproducir el vídeo."];
        }
    });
}

@end
