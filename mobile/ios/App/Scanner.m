#import "Scanner.h"
#import "Platform.h"
#import "Chrome.h"
#import <AVFoundation/AVFoundation.h>
#if TARGET_OS_SIMULATOR
#import <CoreImage/CoreImage.h>
#endif

@interface Scanner : UIViewController <AVCaptureMetadataOutputObjectsDelegate>
@end

static __weak Scanner *scanner;

@implementation Scanner {
    AVCaptureSession *_session;
    AVCaptureVideoPreviewLayer *_preview;
    UILabel *_title, *_count, *_note;
    UIProgressView *_progress;
    UIButton *_settings;
    NSString *_last;
    NSTimer *_feed;
}

static UILabel *label(CGFloat size, UIFontWeight weight) {
    UILabel *l = [UILabel new];
    l.font = [UIFont systemFontOfSize:size weight:weight];
    l.textColor = UIColor.whiteColor;
    l.textAlignment = NSTextAlignmentCenter;
    l.numberOfLines = 0;
    return l;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    self.view.tintColor = DrainAccent();
    // Over a camera, always the dark look.
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;

    _title = label(17, UIFontWeightSemibold);
    _title.text = @"Point at the codes on your computer";
    _count = label(15, UIFontWeightRegular);
    _note = label(13, UIFontWeightRegular);
    _note.textColor = UIColor.systemOrangeColor;
    _progress = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    _progress.hidden = YES;

    _settings = [UIButton buttonWithType:UIButtonTypeSystem];
    [_settings setTitle:@"Open Settings" forState:UIControlStateNormal];
    [_settings addAction:[UIAction actionWithHandler:^(UIAction *a) {
        [UIApplication.sharedApplication openURL:[NSURL URLWithString:UIApplicationOpenSettingsURLString] options:@{} completionHandler:nil];
    }] forControlEvents:UIControlEventTouchUpInside];
    _settings.hidden = YES;

    __weak Scanner *weak = self;
    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"Close" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:17];
    [close addAction:[UIAction actionWithHandler:^(UIAction *a) {
        [weak dismissViewControllerAnimated:YES completion:nil];
    }] forControlEvents:UIControlEventTouchUpInside];

    UIStackView *bottom = [[UIStackView alloc] initWithArrangedSubviews:@[ _progress, _count, _note, _settings, close ]];
    bottom.axis = UILayoutConstraintAxisVertical;
    bottom.spacing = 14;
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    for (UIView *view in @[ _title, bottom ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:view];
        [view.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:24].active = YES;
        [view.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-24].active = YES;
    }
    [_title.topAnchor constraintEqualToAnchor:safe.topAnchor constant:24].active = YES;
    [bottom.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-16].active = YES;

    [self camera];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    _preview.frame = self.view.bounds;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    UIApplication.sharedApplication.idleTimerDisabled = YES;
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    UIApplication.sharedApplication.idleTimerDisabled = NO;
    [_feed invalidate];
    AVCaptureSession *session = _session;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ [session stopRunning]; });
}

- (void)denied {
    _title.text = @"drain can't use the camera";
    _count.text = @"Allow it in Settings to scan your computer's codes.";
    _settings.hidden = NO;
}

- (void)camera {
#if TARGET_OS_SIMULATOR
    if ([self simulate]) return;
#endif
    switch ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo]) {
        case AVAuthorizationStatusAuthorized: [self start]; break;
        case AVAuthorizationStatusNotDetermined: {
            [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL yes) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (yes) [self start];
                    else [self denied];
                });
            }];
            break;
        }
        default: [self denied]; break;
    }
}

- (void)start {
    AVCaptureDevice *camera = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
    AVCaptureDeviceInput *input = camera ? [AVCaptureDeviceInput deviceInputWithDevice:camera error:nil] : nil;
    AVCaptureSession *session = [AVCaptureSession new];
    AVCaptureMetadataOutput *output = [AVCaptureMetadataOutput new];
    if (!input || ![session canAddInput:input] || ![session canAddOutput:output]) {
        _title.text = @"No camera to scan with";
        return;
    }
    [session addInput:input];
    [session addOutput:output];
    [output setMetadataObjectsDelegate:self queue:dispatch_get_main_queue()];
    if (![output.availableMetadataObjectTypes containsObject:AVMetadataObjectTypeQRCode]) return;
    output.metadataObjectTypes = @[ AVMetadataObjectTypeQRCode ];
    _session = session;
    _preview = [AVCaptureVideoPreviewLayer layerWithSession:session];
    _preview.videoGravity = AVLayerVideoGravityResizeAspectFill;
    _preview.frame = self.view.bounds;
    [self.view.layer insertSublayer:_preview atIndex:0];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ [session startRunning]; });
}

- (void)captureOutput:(AVCaptureOutput *)output didOutputMetadataObjects:(NSArray<__kindof AVMetadataObject *> *)objects
       fromConnection:(AVCaptureConnection *)connection {
    for (AVMetadataObject *object in objects)
        if ([object isKindOfClass:AVMetadataMachineReadableCodeObject.class])
            [self found:((AVMetadataMachineReadableCodeObject *)object).stringValue];
}

/// The camera sees a code many times over; Blood is told once while it stays.
- (void)found:(NSString *)text {
    if (!text || text.length > 1000 || [text isEqualToString:_last]) return;
    _last = [text copy];
    DrainScanned(text);
}

- (void)show:(NSDictionary *)state {
    int got = [state[@"got"] intValue], total = [state[@"total"] intValue];
    if (total > 0) {
        _progress.hidden = NO;
        [_progress setProgress:(float)got / total animated:YES];
        _count.text = [NSString stringWithFormat:@"%d of %d", got, total];
    }
    _note.text = state[@"note"];
}

#if TARGET_OS_SIMULATOR
// The simulator has no camera. For the tests, DRAIN_SCAN_FEED is a folder of pictures of codes
// (read by CoreImage) and of text files with a code's words on each line, shown in turn;
// DRAIN_SCAN_DENIED acts as a refused camera. None of this is in a build for a phone.
- (BOOL)simulate {
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    if (env[@"DRAIN_SCAN_DENIED"]) { [self denied]; return YES; }
    NSString *dir = env[@"DRAIN_SCAN_FEED"];
    if (!dir) return NO;
    NSMutableArray<NSString *> *codes = [NSMutableArray array];
    CIDetector *detector = [CIDetector detectorOfType:CIDetectorTypeQRCode context:nil options:nil];
    for (NSString *name in [[NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil] sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *path = [dir stringByAppendingPathComponent:name];
        if ([name hasSuffix:@".png"]) {
            CIImage *image = [CIImage imageWithContentsOfURL:[NSURL fileURLWithPath:path]];
            for (CIFeature *found in image ? [detector featuresInImage:image] : @[])
                [codes addObject:((CIQRCodeFeature *)found).messageString ?: @""];
        } else if ([name hasSuffix:@".txt"]) {
            NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
            for (NSString *line in [text componentsSeparatedByString:@"\n"])
                if (line.length) [codes addObject:line];
        }
    }
    __block NSUInteger at = 0;
    __weak Scanner *weak = self;
    _feed = [NSTimer scheduledTimerWithTimeInterval:0.3 repeats:YES block:^(NSTimer *timer) {
        if (codes.count) [weak found:codes[at++ % codes.count]];
    }];
    return YES;
}
#endif
@end

void DrainScan(UIViewController *over) {
    Scanner *next = [Scanner new];
    next.modalPresentationStyle = UIModalPresentationOverFullScreen;
    scanner = next;
    [over presentViewController:next animated:YES completion:nil];
}

void DrainScanState(NSDictionary *state) { [scanner show:state]; }

void DrainScanDone(void) {
    if (!scanner) return;
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    [scanner dismissViewControllerAnimated:NO completion:nil];
    scanner = nil;
}
