#import <UIKit/UIKit.h>
#import <stdlib.h>

void FDMRunIconRegressionTests(void);
void FDMRunFormRegressionTests(void);
void FDMRunSettingsRegressionTests(void);
void FDMRunDownloadUIRegressionTests(void);
void FDMRunPasswordRegressionTests(void);
void FDMRunPageNavigationRegressionTests(void (^completion)(NSException *));

// Checkpoints stay in the fixture container so a stuck or crashed simulator run still reports
// the last completed stage to the host runner.
void FDMTestProgress(NSString *stage) {
    NSString *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    if (!documents.length) return;
    NSString *path = [documents stringByAppendingPathComponent:@"regression-progress.txt"];
    NSString *line = [NSString stringWithFormat:@"%.3f %@\n", NSDate.date.timeIntervalSince1970, stage];
    NSFileManager *manager = [NSFileManager defaultManager];
    if (![manager fileExistsAtPath:path]) [manager createFileAtPath:path contents:nil attributes:nil];
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!handle) return;
    [handle seekToEndOfFile];
    [handle writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
    [handle closeFile];
}

static void FDMFinishSimulatorRegression(NSException *exception) {
    NSString *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *result = exception ? [NSString stringWithFormat:@"FAIL %@: %@", exception.name, exception.reason] : @"PASS";
    FDMTestProgress(@"finish");
    [result writeToFile:[documents stringByAppendingPathComponent:@"regression-result.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    NSLog(@"FocusDM simulator icon regression %@", result);
}

@interface FDMRegressionAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation FDMRegressionAppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = [UIViewController new];
    [self.window makeKeyAndVisible];
    // Use a run-loop timer, not one long main-dispatch block: nested fixture waits must be able
    // to drain queued main-queue completions (such as the icon store's deferred warm
    // callbacks) without dispatch queue reentrancy suppression.
    [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:NO block:^(NSTimer *timer) {
        @try {
            NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"focusdm-icons-regression-" stringByAppendingString:NSUUID.UUID.UUIDString]];
            NSError *error = nil;
            if (![[NSFileManager defaultManager] createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:&error]) [NSException raise:@"FixtureCreation" format:@"%@", error];
            setenv("FDM_TEST_DOCUMENTS", root.fileSystemRepresentation, 1);
            FDMTestProgress(@"icon-start");
            FDMRunIconRegressionTests();
            FDMTestProgress(@"icon-done");
            FDMRunFormRegressionTests();
            FDMTestProgress(@"forms-done");
            FDMRunSettingsRegressionTests();
            FDMTestProgress(@"settings-done");
            FDMRunDownloadUIRegressionTests();
            FDMTestProgress(@"download-ui-done");
            FDMRunPasswordRegressionTests();
            FDMTestProgress(@"password-done");
            FDMRunPageNavigationRegressionTests(^(NSException *exception) {
                FDMTestProgress(@"page-navigation-completion");
                FDMFinishSimulatorRegression(exception);
            });
        } @catch (NSException *exception) {
            FDMFinishSimulatorRegression(exception);
        }
    }];
    return YES;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(FDMRegressionAppDelegate.class));
    }
}
