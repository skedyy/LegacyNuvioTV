// NVDeviceLoginViewController.m
#import "NVDeviceLoginViewController.h"
#import "NVAuth.h"
#import "NVTheme.h"
#import <CoreImage/CoreImage.h>

static UIImage *NVQRImage(NSString *text, CGFloat size) {
    CIFilter *f = [CIFilter filterWithName:@"CIQRCodeGenerator"];
    [f setValue:[text dataUsingEncoding:NSUTF8StringEncoding] forKey:@"inputMessage"];
    [f setValue:@"M" forKey:@"inputCorrectionLevel"];
    CIImage *out = f.outputImage;
    if (!out) return nil;
    CGFloat scale = size / out.extent.size.width;
    CIImage *scaled = [out imageByApplyingTransform:CGAffineTransformMakeScale(scale, scale)];
    CIContext *ctx = [CIContext contextWithOptions:nil];
    CGImageRef cg = [ctx createCGImage:scaled fromRect:scaled.extent];
    UIImage *img = [UIImage imageWithCGImage:cg scale:1 orientation:UIImageOrientationUp];
    CGImageRelease(cg);
    return img;
}

@interface NVDeviceLoginViewController ()
@property (nonatomic, strong) UIImageView *qrView;
@property (nonatomic, strong) UILabel *codeLabel;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *retryButton;
@property (nonatomic, assign) BOOL finished;
@end

@implementation NVDeviceLoginViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Iniciar sesión";
    self.view.backgroundColor = [NVTheme background];
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Cancelar" style:UIBarButtonItemStylePlain
                                        target:self action:@selector(cancelTapped)];

    self.qrView = [[UIImageView alloc] init];
    self.qrView.backgroundColor = [UIColor whiteColor];
    self.qrView.contentMode = UIViewContentModeScaleAspectFit;
    self.qrView.layer.cornerRadius = 8;
    self.qrView.clipsToBounds = YES;

    self.codeLabel = [[UILabel alloc] init];
    self.codeLabel.font = [UIFont boldSystemFontOfSize:36];
    self.codeLabel.textColor = [UIColor whiteColor];
    self.codeLabel.textAlignment = NSTextAlignmentCenter;

    self.statusLabel = [[UILabel alloc] init];
    self.statusLabel.font = [UIFont systemFontOfSize:15];
    self.statusLabel.textColor = [NVTheme secondaryText];
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.numberOfLines = 0;

    self.retryButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.retryButton setTitle:@"Pedir código nuevo" forState:UIControlStateNormal];
    self.retryButton.hidden = YES;
    [self.retryButton addTarget:self action:@selector(retryTapped)
               forControlEvents:UIControlEventTouchUpInside];

    [self.view addSubview:self.qrView];
    [self.view addSubview:self.codeLabel];
    [self.view addSubview:self.statusLabel];
    [self.view addSubview:self.retryButton];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(authChanged)
                                                 name:NVAuthStateChangedNotification
                                               object:nil];
    [self authChanged];
    if ([NVAuthManager shared].state != NVAuthStateWaitingForApproval) {
        [[NVAuthManager shared] startDeviceLogin];
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:NVAuthStateChangedNotification
                                                  object:nil];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = self.view.bounds.size.width;
    CGFloat top = self.topLayoutGuide.length + 24;
    CGFloat qr = 240;
    self.qrView.frame = CGRectMake((w - qr) / 2, top, qr, qr);
    self.codeLabel.frame = CGRectMake(20, CGRectGetMaxY(self.qrView.frame) + 20, w - 40, 44);
    self.statusLabel.frame = CGRectMake(24, CGRectGetMaxY(self.codeLabel.frame) + 12, w - 48, 60);
    self.retryButton.frame = CGRectMake(24, CGRectGetMaxY(self.statusLabel.frame) + 12, w - 48, 44);
}

- (void)authChanged {
    NVAuthManager *auth = [NVAuthManager shared];
    switch (auth.state) {
        case NVAuthStateSignedIn:
            if (!self.finished) {
                self.finished = YES;
                [self dismissViewControllerAnimated:YES completion:nil];
            }
            return;

        case NVAuthStateWaitingForApproval:
            if (auth.verificationURL.length > 0) {
                self.qrView.image = NVQRImage(auth.verificationURL, 240);
            }
            self.codeLabel.text = auth.userCode ?: @"";
            self.retryButton.hidden = YES;
            break;

        default:
            self.qrView.image = nil;
            self.codeLabel.text = @"";
            self.retryButton.hidden = NO;
            break;
    }

    self.statusLabel.text = auth.statusMessage ?: @"";
    [self.view setNeedsLayout];
}

- (void)retryTapped {
    [[NVAuthManager shared] startDeviceLogin];
}

- (void)cancelTapped {
    [[NVAuthManager shared] cancelDeviceLogin];
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end
