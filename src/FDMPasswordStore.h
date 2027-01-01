#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Saved logins owned by Focus PasswordManager (NSUserDefaults suite com.focus.passwordmanager).
// This wrapper never logs credential values and keeps the host record format intact.
FOUNDATION_EXPORT NSString *const FDMPasswordStoreErrorDomain;
FOUNDATION_EXPORT NSString *const FDMPasswordRecordIDKey;
FOUNDATION_EXPORT NSString *const FDMPasswordRecordHostnameKey;
FOUNDATION_EXPORT NSString *const FDMPasswordRecordFormSubmitURLKey;
FOUNDATION_EXPORT NSString *const FDMPasswordRecordUsernameKey;
FOUNDATION_EXPORT NSString *const FDMPasswordRecordUsernameFieldKey;
FOUNDATION_EXPORT NSString *const FDMPasswordRecordPasswordKey;
FOUNDATION_EXPORT NSString *const FDMPasswordRecordPasswordFieldKey;

@interface FDMPasswordStore : NSObject
// Host PasswordManager/PasswordModel are resolved at runtime so the dylib links without host headers.
+ (BOOL)isAvailable;
// Returns copied records with passwordId plus the six editable string fields; nil when unavailable.
+ (nullable NSArray<NSDictionary<NSString *, NSString *> *> *)allPasswords;
// Accepts a bare host, host:port, or full URL; returns the lowercase host or an empty string.
+ (NSString *)normalizedHostname:(NSString *)input;
+ (BOOL)addPasswordWithFields:(NSDictionary<NSString *, NSString *> *)fields error:(NSError * _Nullable * _Nullable)error;
+ (BOOL)updatePasswordWithID:(NSString *)passwordID fields:(NSDictionary<NSString *, NSString *> *)fields error:(NSError * _Nullable * _Nullable)error;
+ (BOOL)deletePasswordWithID:(NSString *)passwordID error:(NSError * _Nullable * _Nullable)error;
+ (BOOL)clearAllPasswordsWithError:(NSError * _Nullable * _Nullable)error;
@end

NS_ASSUME_NONNULL_END
