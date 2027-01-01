#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^FDMPasswordAuthCompletion)(BOOL success, NSError * _Nullable error);

@interface FDMPasswordAuth : NSObject
+ (void)authenticateWithReason:(NSString *)reason completion:(FDMPasswordAuthCompletion)completion;
#ifdef FDM_TESTING
typedef void (^FDMPasswordAuthHandler)(NSString *reason, FDMPasswordAuthCompletion completion);
+ (void)setAuthenticationHandlerForTesting:(nullable FDMPasswordAuthHandler)handler;
#endif
@end

NS_ASSUME_NONNULL_END
