#import "FDMPasswordAuth.h"
#import <LocalAuthentication/LocalAuthentication.h>

#ifdef FDM_TESTING
static FDMPasswordAuthHandler FDMPasswordAuthTestingHandler;
#endif

@implementation FDMPasswordAuth

+ (void)authenticateWithReason:(NSString *)reason completion:(FDMPasswordAuthCompletion)completion {
    if (!completion) return;
#ifdef FDM_TESTING
    FDMPasswordAuthHandler handler = FDMPasswordAuthTestingHandler;
    if (handler) {
        handler(reason, completion);
        return;
    }
#endif
    LAContext *context = [[LAContext alloc] init];
    context.localizedCancelTitle = @"取消";
    context.localizedFallbackTitle = @"输入设备密码";
    NSError *error = nil;
    if (![context canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication error:&error]) {
        NSError *failure = error ?: [NSError errorWithDomain:LAErrorDomain code:LAErrorAuthenticationFailed userInfo:@{NSLocalizedDescriptionKey: @"无法启动身份验证。"}];
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(NO, failure);
        });
        return;
    }
    [context evaluatePolicy:LAPolicyDeviceOwnerAuthentication localizedReason:reason reply:^(BOOL success, NSError * _Nullable evalError) {
        (void)context;
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(success, evalError);
        });
    }];
}

#ifdef FDM_TESTING
+ (void)setAuthenticationHandlerForTesting:(nullable FDMPasswordAuthHandler)handler {
    FDMPasswordAuthTestingHandler = [handler copy];
}
#endif

@end
