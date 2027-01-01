#import "FDMPasswordStore.h"
#import "FDMCommon.h"
#import <objc/message.h>
#import <objc/runtime.h>

NSString *const FDMPasswordStoreErrorDomain = @"FDMPasswordStore";
NSString *const FDMPasswordRecordIDKey = @"passwordId";
NSString *const FDMPasswordRecordHostnameKey = @"hostname";
NSString *const FDMPasswordRecordFormSubmitURLKey = @"formSubmitURL";
NSString *const FDMPasswordRecordUsernameKey = @"username";
NSString *const FDMPasswordRecordUsernameFieldKey = @"usernameField";
NSString *const FDMPasswordRecordPasswordKey = @"password";
NSString *const FDMPasswordRecordPasswordFieldKey = @"passwordField";

static NSString *const FDMPasswordSuiteName = @"com.focus.passwordmanager";
static NSString *const FDMPasswordDefaultsKey = @"saved_passwords_data";

typedef NS_ENUM(NSInteger, FDMPasswordStoreErrorCode) {
    FDMPasswordStoreErrorUnavailable = 1,
    FDMPasswordStoreErrorInvalidHostname = 2,
    FDMPasswordStoreErrorInvalidUsername = 3,
    FDMPasswordStoreErrorInvalidPassword = 4,
    FDMPasswordStoreErrorDuplicate = 5,
    FDMPasswordStoreErrorMissing = 6,
    FDMPasswordStoreErrorWriteFailed = 7,
};

static NSError *FDMPasswordError(FDMPasswordStoreErrorCode code, NSString *message) {
    return [NSError errorWithDomain:FDMPasswordStoreErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey: message}];
}
static void FDMPasswordFail(NSError * _Nullable * _Nullable error, FDMPasswordStoreErrorCode code, NSString *message) {
    if (error) *error = FDMPasswordError(code, message);
}
static NSArray<NSString *> *FDMPasswordEditableKeys(void) {
    return @[FDMPasswordRecordHostnameKey, FDMPasswordRecordFormSubmitURLKey, FDMPasswordRecordUsernameKey,
             FDMPasswordRecordUsernameFieldKey, FDMPasswordRecordPasswordKey, FDMPasswordRecordPasswordFieldKey];
}
static NSUserDefaults * _Nullable FDMPasswordDefaults(void) {
    return [[NSUserDefaults alloc] initWithSuiteName:FDMPasswordSuiteName];
}
static NSString *FDMPasswordTrim(NSString * _Nullable value) {
    return [(value ?: @"") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}
static id _Nullable FDMPasswordManager(Class managerClass) {
    SEL shared = NSSelectorFromString(@"sharedInstance");
    if (![managerClass respondsToSelector:shared]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(managerClass, shared);
}
static BOOL FDMPasswordSetString(id model, NSString *selectorName, NSString *value) {
    SEL selector = NSSelectorFromString(selectorName);
    if (![model respondsToSelector:selector]) return NO;
    ((void (*)(id, SEL, id))objc_msgSend)(model, selector, value);
    return YES;
}
static BOOL FDMPasswordApplyFields(id model, NSDictionary<NSString *, NSString *> *fields, NSString * _Nullable passwordID) {
    if (passwordID.length && !FDMPasswordSetString(model, @"setPasswordId:", passwordID)) return NO;
    NSDictionary<NSString *, NSString *> *selectors = @{
        FDMPasswordRecordHostnameKey: @"setHostname:",
        FDMPasswordRecordFormSubmitURLKey: @"setFormSubmitURL:",
        FDMPasswordRecordUsernameKey: @"setUsername:",
        FDMPasswordRecordUsernameFieldKey: @"setUsernameField:",
        FDMPasswordRecordPasswordKey: @"setPassword:",
        FDMPasswordRecordPasswordFieldKey: @"setPasswordField:",
    };
    for (NSString *key in FDMPasswordEditableKeys()) {
        NSString *value = fields[key] ?: @"";
        if (!FDMPasswordSetString(model, selectors[key], value)) return NO;
    }
    return YES;
}
static NSString *FDMPasswordModelString(id model, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    if (![model respondsToSelector:selector]) return @"";
    id value = ((id (*)(id, SEL))objc_msgSend)(model, selector);
    return [value isKindOfClass:NSString.class] ? value : @"";
}
static NSDictionary<NSString *, NSString *> * _Nullable FDMPasswordRecordFromModel(id model) {
    NSString *passwordID = FDMPasswordModelString(model, @"passwordId");
    if (!passwordID.length) return nil;
    NSMutableDictionary<NSString *, NSString *> *record = [NSMutableDictionary dictionary];
    record[FDMPasswordRecordIDKey] = passwordID;
    for (NSString *key in FDMPasswordEditableKeys()) record[key] = FDMPasswordModelString(model, key);
    return [record copy];
}
static NSDictionary<NSString *, NSString *> * _Nullable FDMPasswordFind(NSArray<NSDictionary<NSString *, NSString *> *> *records, NSString *passwordID) {
    for (NSDictionary<NSString *, NSString *> *record in records) {
        if ([FDMString(record[FDMPasswordRecordIDKey]) isEqualToString:passwordID]) return record;
    }
    return nil;
}
static BOOL FDMPasswordFieldsEqual(NSDictionary<NSString *, NSString *> *a, NSDictionary<NSString *, NSString *> *b) {
    for (NSString *key in FDMPasswordEditableKeys()) {
        if (![(a[key] ?: @"") isEqualToString:(b[key] ?: @"")]) return NO;
    }
    return YES;
}

@implementation FDMPasswordStore

+ (BOOL)isAvailable {
    Class managerClass = NSClassFromString(@"PasswordManager");
    Class modelClass = NSClassFromString(@"PasswordModel");
    if (!managerClass || !modelClass) return NO;
    id manager = FDMPasswordManager(managerClass);
    if (!manager) return NO;
    for (NSString *name in @[@"getAllSavedPasswords", @"saveNewPassword:", @"updatePassword:", @"clearAllPasswords"]) {
        if (![manager respondsToSelector:NSSelectorFromString(name)]) return NO;
    }
    return YES;
}

+ (NSString *)normalizedHostname:(NSString *)input {
    NSString *trimmed = FDMPasswordTrim(input);
    if (!trimmed.length) return @"";
    if ([trimmed rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location != NSNotFound) return @"";
    BOOL hasScheme = [trimmed rangeOfString:@"://"].location != NSNotFound;
    if (!hasScheme && [trimmed containsString:@"@"]) return @"";
    NSString *candidate = hasScheme ? trimmed : [@"https://" stringByAppendingString:trimmed];
    NSString *host = [NSURLComponents componentsWithString:candidate].host;
    if (!host.length) host = [NSURL URLWithString:candidate].host;
    if (!host.length) return @"";
    if ([host rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location != NSNotFound) return @"";
    for (NSString *bad in @[@"/", @"@", @"?", @"#"]) if ([host containsString:bad]) return @"";
    return host.lowercaseString;
}

+ (nullable NSDictionary<NSString *, NSString *> *)sanitizedFields:(NSDictionary<NSString *, NSString *> *)fields error:(NSError * _Nullable * _Nullable)error {
    NSString *hostname = [self normalizedHostname:FDMString(fields[FDMPasswordRecordHostnameKey]) ?: @""];
    if (!hostname.length) { FDMPasswordFail(error, FDMPasswordStoreErrorInvalidHostname, @"请填写有效的网站主机名或网址，例如 example.com。"); return nil; }
    NSString *username = FDMPasswordTrim(FDMString(fields[FDMPasswordRecordUsernameKey]));
    if (!username.length) { FDMPasswordFail(error, FDMPasswordStoreErrorInvalidUsername, @"请填写用户名。"); return nil; }
    NSString *password = FDMString(fields[FDMPasswordRecordPasswordKey]) ?: @"";
    if (!password.length) { FDMPasswordFail(error, FDMPasswordStoreErrorInvalidPassword, @"请填写密码。"); return nil; }
    return @{
        FDMPasswordRecordHostnameKey: hostname,
        FDMPasswordRecordFormSubmitURLKey: FDMPasswordTrim(FDMString(fields[FDMPasswordRecordFormSubmitURLKey])),
        FDMPasswordRecordUsernameKey: username,
        FDMPasswordRecordUsernameFieldKey: FDMPasswordTrim(FDMString(fields[FDMPasswordRecordUsernameFieldKey])),
        FDMPasswordRecordPasswordKey: password,
        FDMPasswordRecordPasswordFieldKey: FDMPasswordTrim(FDMString(fields[FDMPasswordRecordPasswordFieldKey])),
    };
}

+ (BOOL)hasConflictInRecords:(NSArray<NSDictionary<NSString *, NSString *> *> *)records hostname:(NSString *)hostname username:(NSString *)username excludingID:(NSString * _Nullable)excludeID {
    for (NSDictionary<NSString *, NSString *> *record in records) {
        NSString *recordID = FDMString(record[FDMPasswordRecordIDKey]);
        if (excludeID.length && [recordID isEqualToString:excludeID]) continue;
        NSString *recordHost = FDMString(record[FDMPasswordRecordHostnameKey]) ?: @"";
        NSString *recordUser = FDMString(record[FDMPasswordRecordUsernameKey]) ?: @"";
        if ([recordHost caseInsensitiveCompare:hostname] == NSOrderedSame && [recordUser isEqualToString:username]) return YES;
    }
    return NO;
}

+ (nullable NSArray<NSDictionary<NSString *, NSString *> *> *)allPasswords {
    if (![self isAvailable]) return nil;
    Class managerClass = NSClassFromString(@"PasswordManager");
    id manager = FDMPasswordManager(managerClass);
    if (!manager) return nil;
    id models = ((id (*)(id, SEL))objc_msgSend)(manager, NSSelectorFromString(@"getAllSavedPasswords"));
    if (![models isKindOfClass:NSArray.class]) return @[];
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *records = [NSMutableArray array];
    for (id model in (NSArray *)models) {
        NSDictionary<NSString *, NSString *> *record = FDMPasswordRecordFromModel(model);
        if (record) [records addObject:record];
    }
    return [records copy];
}

+ (BOOL)addPasswordWithFields:(NSDictionary<NSString *, NSString *> *)fields error:(NSError * _Nullable * _Nullable)error {
    NSDictionary<NSString *, NSString *> *clean = [self sanitizedFields:fields error:error];
    if (!clean) return NO;
    if (![self isAvailable]) { FDMPasswordFail(error, FDMPasswordStoreErrorUnavailable, @"当前版本不支持管理保存的密码。"); return NO; }
    NSArray<NSDictionary<NSString *, NSString *> *> *existing = [self allPasswords];
    if (!existing) { FDMPasswordFail(error, FDMPasswordStoreErrorUnavailable, @"无法读取保存的密码。"); return NO; }
    if ([self hasConflictInRecords:existing hostname:clean[FDMPasswordRecordHostnameKey] username:clean[FDMPasswordRecordUsernameKey] excludingID:nil]) {
        FDMPasswordFail(error, FDMPasswordStoreErrorDuplicate, @"该网站已保存相同的用户名，请直接编辑已有记录。"); return NO;
    }
    Class managerClass = NSClassFromString(@"PasswordManager");
    Class modelClass = NSClassFromString(@"PasswordModel");
    id manager = FDMPasswordManager(managerClass);
    id model = [[modelClass alloc] init];
    NSString *passwordID = model ? FDMPasswordModelString(model, @"passwordId") : @"";
    if (!manager || !model || !passwordID.length || !FDMPasswordApplyFields(model, clean, nil)) {
        FDMPasswordFail(error, FDMPasswordStoreErrorWriteFailed, @"无法创建密码记录。"); return NO;
    }
    ((void (*)(id, SEL, id))objc_msgSend)(manager, NSSelectorFromString(@"saveNewPassword:"), model);
    NSDictionary<NSString *, NSString *> *saved = FDMPasswordFind([self allPasswords] ?: @[], passwordID);
    if (!saved || !FDMPasswordFieldsEqual(saved, clean)) {
        FDMPasswordFail(error, FDMPasswordStoreErrorWriteFailed, @"保存失败，系统未写入这条密码记录（可能该网站和用户名已存在）。"); return NO;
    }
    return YES;
}

+ (BOOL)updatePasswordWithID:(NSString *)passwordID fields:(NSDictionary<NSString *, NSString *> *)fields error:(NSError * _Nullable * _Nullable)error {
    NSDictionary<NSString *, NSString *> *clean = [self sanitizedFields:fields error:error];
    if (!clean) return NO;
    if (![self isAvailable]) { FDMPasswordFail(error, FDMPasswordStoreErrorUnavailable, @"当前版本不支持管理保存的密码。"); return NO; }
    if (!FDMString(passwordID).length) { FDMPasswordFail(error, FDMPasswordStoreErrorMissing, @"原记录不存在，可能已被删除。"); return NO; }
    NSArray<NSDictionary<NSString *, NSString *> *> *existing = [self allPasswords];
    if (!existing) { FDMPasswordFail(error, FDMPasswordStoreErrorUnavailable, @"无法读取保存的密码。"); return NO; }
    if (!FDMPasswordFind(existing, passwordID)) { FDMPasswordFail(error, FDMPasswordStoreErrorMissing, @"原记录不存在，可能已被删除。"); return NO; }
    if ([self hasConflictInRecords:existing hostname:clean[FDMPasswordRecordHostnameKey] username:clean[FDMPasswordRecordUsernameKey] excludingID:passwordID]) {
        FDMPasswordFail(error, FDMPasswordStoreErrorDuplicate, @"该网站已保存相同的用户名，请直接编辑另一条记录。"); return NO;
    }
    Class managerClass = NSClassFromString(@"PasswordManager");
    Class modelClass = NSClassFromString(@"PasswordModel");
    id manager = FDMPasswordManager(managerClass);
    id model = [[modelClass alloc] init];
    if (!manager || !model || !FDMPasswordApplyFields(model, clean, passwordID)) {
        FDMPasswordFail(error, FDMPasswordStoreErrorWriteFailed, @"无法创建更新后的密码记录。"); return NO;
    }
    ((void (*)(id, SEL, id))objc_msgSend)(manager, NSSelectorFromString(@"updatePassword:"), model);
    NSDictionary<NSString *, NSString *> *saved = FDMPasswordFind([self allPasswords] ?: @[], passwordID);
    if (!saved || !FDMPasswordFieldsEqual(saved, clean)) {
        FDMPasswordFail(error, FDMPasswordStoreErrorWriteFailed, @"更新失败，系统未写入修改后的密码记录。"); return NO;
    }
    return YES;
}

+ (BOOL)deletePasswordWithID:(NSString *)passwordID error:(NSError * _Nullable * _Nullable)error {
    if (![self isAvailable]) { FDMPasswordFail(error, FDMPasswordStoreErrorUnavailable, @"当前版本不支持管理保存的密码。"); return NO; }
    if (!FDMString(passwordID).length) { FDMPasswordFail(error, FDMPasswordStoreErrorMissing, @"原记录不存在，可能已被删除。"); return NO; }
    NSUserDefaults *defaults = FDMPasswordDefaults();
    if (!defaults) { FDMPasswordFail(error, FDMPasswordStoreErrorWriteFailed, @"无法访问保存的密码。"); return NO; }
    id raw = [defaults objectForKey:FDMPasswordDefaultsKey];
    if (![raw isKindOfClass:NSArray.class]) { FDMPasswordFail(error, FDMPasswordStoreErrorMissing, @"原记录不存在，可能已被删除。"); return NO; }
    NSMutableArray *kept = [NSMutableArray array];
    BOOL found = NO;
    for (id item in (NSArray *)raw) {
        NSString *recordID = [item isKindOfClass:NSDictionary.class] ? FDMString(((NSDictionary *)item)[FDMPasswordRecordIDKey]) : nil;
        if (recordID.length && [recordID isEqualToString:passwordID]) { found = YES; continue; }
        [kept addObject:item];
    }
    if (!found) { FDMPasswordFail(error, FDMPasswordStoreErrorMissing, @"原记录不存在，可能已被删除。"); return NO; }
    [defaults setObject:[kept copy] forKey:FDMPasswordDefaultsKey];
    [defaults synchronize];
    id verify = [defaults objectForKey:FDMPasswordDefaultsKey];
    if (![verify isKindOfClass:NSArray.class] || [(NSArray *)verify count] != kept.count) {
        FDMPasswordFail(error, FDMPasswordStoreErrorWriteFailed, @"删除失败，未能写入保存的密码。"); return NO;
    }
    for (id item in (NSArray *)verify) {
        NSString *recordID = [item isKindOfClass:NSDictionary.class] ? FDMString(((NSDictionary *)item)[FDMPasswordRecordIDKey]) : nil;
        if (recordID.length && [recordID isEqualToString:passwordID]) { FDMPasswordFail(error, FDMPasswordStoreErrorWriteFailed, @"删除失败，记录仍然存在。"); return NO; }
    }
    return YES;
}

+ (BOOL)clearAllPasswordsWithError:(NSError * _Nullable * _Nullable)error {
    if (![self isAvailable]) { FDMPasswordFail(error, FDMPasswordStoreErrorUnavailable, @"当前版本不支持管理保存的密码。"); return NO; }
    NSUserDefaults *defaults = FDMPasswordDefaults();
    if (!defaults) { FDMPasswordFail(error, FDMPasswordStoreErrorWriteFailed, @"无法访问保存的密码。"); return NO; }
    [defaults removeObjectForKey:FDMPasswordDefaultsKey];
    [defaults synchronize];
    if ([defaults objectForKey:FDMPasswordDefaultsKey] != nil) { FDMPasswordFail(error, FDMPasswordStoreErrorWriteFailed, @"清除失败，保存的密码仍然存在。"); return NO; }
    return YES;
}

@end
