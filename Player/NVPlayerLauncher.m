// NVPlayerLauncher.m
#import "NVPlayerLauncher.h"
#import "NVAVPlayerViewController.h"
#import "NVVLCPlayerViewController.h"
#import "NVKodiLauncher.h"
#import "NVHistoryStore.h"

typedef NS_ENUM(NSInteger, NVEngine) {
    NVEngineAV = 0,
    NVEngineVLC,
    NVEngineKodi
};

@implementation NVPlayRequest
@end

static void NVAlert(UIViewController *host, NSString *title, NSString *msg) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title
                                                               message:msg
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [host presentViewController:a animated:YES completion:nil];
}

static void NVPresentChoices(UIViewController *host, NVPlayRequest *req, NSInteger exclude, NSString *message);

static void NVStart(UIViewController *host, NVPlayRequest *req, NVEngine engine) {
    if (req.willPlay) req.willPlay();

    switch (engine) {
        case NVEngineAV: {
            NVAVPlayerViewController *avc = [[NVAVPlayerViewController alloc] initWithURL:req.url];
            avc.subtitleType = req.subtitleType;
            avc.subtitleItemID = req.subtitleItemID;
            avc.localSubtitles = req.localSubtitles;

            NSString *iid = req.itemID;
            if (iid.length) {
                avc.startPosition = [[NVHistoryStore shared] resumePositionForItemID:iid];
                avc.onProgress = ^(double pos, double dur) {
                    [[NVHistoryStore shared] updatePosition:pos duration:dur forItemID:iid];
                };
            }

            __weak NVAVPlayerViewController *weakAV = avc;
            avc.onFailure = ^(NSError *error) {
                NVAVPlayerViewController *s = weakAV;
                NSString *msg = [NSString stringWithFormat:@"AVPlayer no pudo reproducirlo: %@",
                                 error.localizedDescription];
                void (^show)(void) = ^{ NVPresentChoices(host, req, NVEngineAV, msg); };
                if (s.presentingViewController) {
                    [s dismissViewControllerAnimated:YES completion:show];
                } else {
                    show();
                }
            };
            [host presentViewController:avc animated:YES completion:nil];
            break;
        }

        case NVEngineVLC: {
            NVVLCPlayerViewController *vlc = [[NVVLCPlayerViewController alloc] initWithURL:req.url
                                                                                      title:req.title];
            vlc.itemID = req.itemID;
            vlc.localSubtitles = req.localSubtitles;
            vlc.subtitleType = req.subtitleType;
            vlc.subtitleItemID = req.subtitleItemID;
            vlc.onFailure = ^(NSString *msg) {
                NVPresentChoices(host, req, NVEngineVLC, msg);
            };
            [host presentViewController:vlc animated:YES completion:nil];
            break;
        }

        case NVEngineKodi: {
            if (![NVKodiLauncher isKodiInstalled]) {
                NVAlert(host, @"Kodi no instalado", @"Kodi no está instalado en este iPad.");
                break;
            }
            NSString *path = req.url.isFileURL ? req.url.path : req.url.absoluteString;
            double start = req.itemID.length
                ? [[NVHistoryStore shared] resumePositionForItemID:req.itemID] : 0;
            [NVKodiLauncher beginTrackingItemID:req.itemID];
            [NVKodiLauncher playLocalFile:path startSeconds:start completion:^(NSError *err) {
                if (err) NVAlert(host, @"Kodi", err.localizedDescription);
            }];
            break;
        }
    }
}

static void NVPresentChoices(UIViewController *host, NVPlayRequest *req, NSInteger exclude, NSString *message) {
    NSString *ext = req.url.pathExtension.lowercaseString;
    BOOL avRisky = [@[@"ts", @"mkv"] containsObject:ext];
    BOOL kodi = [NVKodiLauncher isKodiInstalled];

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Reproducir con"
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleActionSheet];

    if (exclude != NVEngineAV) {
        NSString *t = avRisky ? @"AVPlayer (no garantizado)" : @"AVPlayer (interno)";
        [sheet addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *a) {
            NVStart(host, req, NVEngineAV);
        }]];
    }
    if (exclude != NVEngineVLC) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"VLC (interno)" style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *a) {
            NVStart(host, req, NVEngineVLC);
        }]];
    }
    if (exclude != NVEngineKodi) {
        NSString *t = kodi ? @"Kodi (externo)" : @"Kodi (no instalado)";
        [sheet addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *a) {
            NVStart(host, req, NVEngineKodi);
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];

    UIPopoverPresentationController *pop = sheet.popoverPresentationController;
    if (pop) {
        pop.sourceView = host.view;
        pop.sourceRect = CGRectMake(CGRectGetMidX(host.view.bounds), CGRectGetMidY(host.view.bounds), 1, 1);
        pop.permittedArrowDirections = 0;
    }
    [host presentViewController:sheet animated:YES completion:nil];
}

@implementation NVPlayerLauncher

+ (void)presentChoicesFrom:(UIViewController *)host request:(NVPlayRequest *)req {
    NVPresentChoices(host, req, -1, req.note);
}

@end
