// Focus 2.9.7 saved-password contract fixture. These host stand-ins mirror the
// verified PasswordManager/PasswordModel behavior over the shared NSUserDefaults suite;
// they do not exercise the real Focus app or a device.
#import <UIKit/UIKit.h>
#import <LocalAuthentication/LocalAuthentication.h>
#import <objc/message.h>
#import "FDMPasswordAuth.h"
#import "FDMPasswordStore.h"
#import "FDMNativePages.h"
#import "FDMPageNavigation.h"

static BOOL FDMFakeRejectWrites = NO;
static NSString *const FDMFakeSuite = @"com.focus.passwordmanager";
static NSString *const FDMFakeKey = @"saved_passwords_data";

@interface PasswordModel : NSObject
@property (nonatomic, copy) NSString *passwordId;
@property (nonatomic, copy) NSString *hostname;
@property (nonatomic, copy) NSString *formSubmitURL;
@property (nonatomic, copy) NSString *username;
@property (nonatomic, copy) NSString *usernameField;
@property (nonatomic, copy) NSString *password;
@property (nonatomic, copy) NSString *passwordField;
- (BOOL)isValid;
- (NSDictionary *)toDictionary;
- (instancetype)initWithDictionary:(NSDictionary *)dictionary;
@end

@implementation PasswordModel
- (instancetype)init {
    if ((self = [super init])) _passwordId = NSUUID.UUID.UUIDString;
    return self;
}
- (BOOL)isValid { return self.hostname.length > 0 && self.username.length > 0 && self.password.length > 0; }
- (NSDictionary *)toDictionary {
    return @{@"passwordId": self.passwordId ?: @"", @"hostname": self.hostname ?: @"", @"formSubmitURL": self.formSubmitURL ?: @"",
             @"username": self.username ?: @"", @"usernameField": self.usernameField ?: @"", @"password": self.password ?: @"",
             @"passwordField": self.passwordField ?: @""};
}
- (instancetype)initWithDictionary:(NSDictionary *)dictionary {
    if ((self = [super init])) {
        self.passwordId = dictionary[@"passwordId"];
        self.hostname = dictionary[@"hostname"];
        self.formSubmitURL = dictionary[@"formSubmitURL"];
        self.username = dictionary[@"username"];
        self.usernameField = dictionary[@"usernameField"];
        self.password = dictionary[@"password"];
        self.passwordField = dictionary[@"passwordField"];
    }
    return self;
}
@end

@interface PasswordManager : NSObject
+ (instancetype)sharedInstance;
- (NSArray<PasswordModel *> *)getAllSavedPasswords;
- (void)saveNewPassword:(PasswordModel *)model;
- (void)updatePassword:(PasswordModel *)model;
- (void)clearAllPasswords;
@end

@implementation PasswordManager
+ (instancetype)sharedInstance {
    static PasswordManager *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [[self alloc] init]; });
    return instance;
}
- (NSUserDefaults *)defaults { return [[NSUserDefaults alloc] initWithSuiteName:FDMFakeSuite]; }
- (NSArray *)rawArray {
    id raw = [self.defaults objectForKey:FDMFakeKey];
    return [raw isKindOfClass:NSArray.class] ? raw : nil;
}
- (NSArray<PasswordModel *> *)getAllSavedPasswords {
    NSArray *raw = [self rawArray];
    if (!raw) return @[];
    NSMutableArray *models = [NSMutableArray array];
    for (id item in raw) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        PasswordModel *model = [[PasswordModel alloc] initWithDictionary:item];
        if (model.isValid) [models addObject:model];
    }
    return [models copy];
}
- (void)saveNewPassword:(PasswordModel *)model {
    if (FDMFakeRejectWrites || ![model isValid]) return;
    NSArray *raw = [self rawArray] ?: @[];
    for (NSDictionary *item in raw) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        if ([item[@"hostname"] isEqualToString:model.hostname] && [item[@"username"] isEqualToString:model.username]) return;
    }
    NSMutableArray *updated = [raw mutableCopy];
    [updated addObject:[model toDictionary]];
    [self.defaults setObject:[updated copy] forKey:FDMFakeKey];
    [self.defaults synchronize];
}
- (void)updatePassword:(PasswordModel *)model {
    if (FDMFakeRejectWrites || ![model isValid]) return;
    NSArray *raw = [self rawArray] ?: @[];
    NSMutableArray *updated = [raw mutableCopy];
    for (NSUInteger index = 0; index < updated.count; index++) {
        NSDictionary *item = updated[index];
        if (![item isKindOfClass:NSDictionary.class]) continue;
        if ([item[@"passwordId"] isEqualToString:model.passwordId]) {
            updated[index] = [model toDictionary];
            [self.defaults setObject:[updated copy] forKey:FDMFakeKey];
            [self.defaults synchronize];
            return;
        }
    }
}
- (void)clearAllPasswords {
    if (FDMFakeRejectWrites) return;
    [self.defaults removeObjectForKey:FDMFakeKey];
    [self.defaults synchronize];
}
@end

static NSUserDefaults *FDMTestDefaults(void) { return [[NSUserDefaults alloc] initWithSuiteName:FDMFakeSuite]; }
static void FDMTestResetStore(void) {
    FDMFakeRejectWrites = NO;
    [FDMTestDefaults() removeObjectForKey:FDMFakeKey];
    [FDMTestDefaults() synchronize];
}
static NSDictionary *FDMTestFields(NSString *host, NSString *user, NSString *password) {
    return @{FDMPasswordRecordHostnameKey: host, FDMPasswordRecordUsernameKey: user, FDMPasswordRecordPasswordKey: password};
}
static NSUInteger FDMTestCount(void) { return [FDMPasswordStore allPasswords].count; }
static void FDMTestCommit(FDMPasswordEditViewController *page, NSError **error) {
    ((BOOL (*)(id, SEL, NSError **))objc_msgSend)(page, NSSelectorFromString(@"commitPasswordWithError:"), error);
}

void FDMRunPasswordRegressionTests(void) {
    NSCAssert(NSThread.isMainThread, @"password regression belongs on the main thread");
    FDMTestResetStore();
    NSCAssert([FDMPasswordStore isAvailable], @"host stand-ins must satisfy availability checks");
    NSCAssert([FDMPasswordStore allPasswords].count == 0, @"fresh store starts empty");
    NSCAssert([[FDMPasswordStore normalizedHostname:@" Example.COM "] isEqualToString:@"example.com"], @"host normalization trims and lowercases");
    NSCAssert([[FDMPasswordStore normalizedHostname:@"https://Example.COM:8443/login?x=1"] isEqualToString:@"example.com"], @"URL input reduces to host");
    NSCAssert([FDMPasswordStore normalizedHostname:@""].length == 0 && [FDMPasswordStore normalizedHostname:@"user@example.com"].length == 0 && [FDMPasswordStore normalizedHostname:@"bad host"].length == 0, @"invalid hosts are rejected");

    // Add: sanitizes fields, preserves password verbatim, creates a fresh host model.
    NSError *error = nil;
    NSDictionary *aliceFields = @{FDMPasswordRecordHostnameKey: @" https://Example.COM/login ", FDMPasswordRecordUsernameKey: @" alice ",
        FDMPasswordRecordPasswordKey: @" s3cret! ", FDMPasswordRecordFormSubmitURLKey: @" https://example.com/post ",
        FDMPasswordRecordUsernameFieldKey: @" user ", FDMPasswordRecordPasswordFieldKey: @" pass "};
    NSCAssert([FDMPasswordStore addPasswordWithFields:aliceFields error:&error], @"add succeeds: %@", error);
    NSCAssert(error == nil, @"success clears error");
    NSArray *all = [FDMPasswordStore allPasswords];
    NSCAssert(all.count == 1, @"one saved record");
    NSDictionary *alice = all[0];
    NSString *aliceID = alice[FDMPasswordRecordIDKey];
    NSCAssert(aliceID.length > 0, @"new record keeps host-generated passwordId");
    NSCAssert([alice[FDMPasswordRecordHostnameKey] isEqualToString:@"example.com"], @"hostname normalized");
    NSCAssert([alice[FDMPasswordRecordUsernameKey] isEqualToString:@"alice"], @"username trimmed");
    NSCAssert([alice[FDMPasswordRecordPasswordKey] isEqualToString:@" s3cret! "], @"password is never trimmed");
    NSCAssert([alice[FDMPasswordRecordFormSubmitURLKey] isEqualToString:@"https://example.com/post"], @"form URL trimmed");
    NSCAssert([alice[FDMPasswordRecordUsernameFieldKey] isEqualToString:@"user"] && [alice[FDMPasswordRecordPasswordFieldKey] isEqualToString:@"pass"], @"selectors trimmed");
    id raw = [FDMTestDefaults() objectForKey:FDMFakeKey];
    NSDictionary *firstStored = [raw isKindOfClass:NSArray.class] ? ((NSArray *)raw).firstObject : nil;
    NSCAssert([firstStored isKindOfClass:NSDictionary.class] && [firstStored[@"password"] isEqualToString:@" s3cret! "], @"host suite key is the storage contract");

    // Validation and duplicate rules.
    error = nil;
    NSCAssert(![FDMPasswordStore addPasswordWithFields:FDMTestFields(@"bad host", @"u", @"p") error:&error] && [error.domain isEqualToString:FDMPasswordStoreErrorDomain], @"invalid host rejected with domain error");
    error = nil;
    NSCAssert(![FDMPasswordStore addPasswordWithFields:FDMTestFields(@"example.com", @"   ", @"p") error:&error] && error.code == 3, @"empty username rejected");
    error = nil;
    NSCAssert(![FDMPasswordStore addPasswordWithFields:FDMTestFields(@"example.com", @"u", @"") error:&error] && error.code == 4, @"empty password rejected");
    error = nil;
    NSCAssert(![FDMPasswordStore addPasswordWithFields:FDMTestFields(@"EXAMPLE.com", @"alice", @"other") error:&error] && error.code == 5, @"duplicate host+username rejected case-insensitively");
    NSCAssert(FDMTestCount() == 1, @"rejected adds write nothing");
    NSCAssert([FDMPasswordStore addPasswordWithFields:FDMTestFields(@"https://b.example.test/signin", @"bob", @"pw-bob") error:&error], @"second host and username accepted: %@", error);
    NSCAssert([FDMPasswordStore addPasswordWithFields:FDMTestFields(@"example.com", @"alice2", @"pw-alice2") error:&error], @"same host with a different username accepted: %@", error);
    NSCAssert(FDMTestCount() == 3, @"three records now");
    all = [FDMPasswordStore allPasswords];
    NSDictionary *bob = nil; NSDictionary *alice2 = nil;
    for (NSDictionary *record in all) {
        if ([record[FDMPasswordRecordUsernameKey] isEqualToString:@"bob"]) bob = record;
        if ([record[FDMPasswordRecordUsernameKey] isEqualToString:@"alice2"]) alice2 = record;
    }
    NSCAssert(bob && [bob[FDMPasswordRecordHostnameKey] isEqualToString:@"b.example.test"], @"URL path stripped for second record");
    NSCAssert(alice2, @"third record readable");

    // Update: same id, in-place replacement, conflict and missing-id rejection.
    error = nil;
    NSDictionary *aliceUpdate = @{FDMPasswordRecordHostnameKey: @"https://Example.com/account", FDMPasswordRecordUsernameKey: @"alice-renamed",
        FDMPasswordRecordPasswordKey: @"new-password", FDMPasswordRecordFormSubmitURLKey: @"", FDMPasswordRecordUsernameFieldKey: @"email", FDMPasswordRecordPasswordFieldKey: @"secret"};
    NSCAssert([FDMPasswordStore updatePasswordWithID:aliceID fields:aliceUpdate error:&error], @"update succeeds: %@", error);
    all = [FDMPasswordStore allPasswords];
    NSCAssert(all.count == 3, @"update never adds a record");
    NSDictionary *updated = nil;
    for (NSDictionary *record in all) if ([record[FDMPasswordRecordIDKey] isEqualToString:aliceID]) updated = record;
    NSCAssert(updated, @"passwordId preserved");
    NSCAssert([updated[FDMPasswordRecordUsernameKey] isEqualToString:@"alice-renamed"] && [updated[FDMPasswordRecordPasswordKey] isEqualToString:@"new-password"], @"fields replaced");
    NSCAssert([updated[FDMPasswordRecordHostnameKey] isEqualToString:@"example.com"] && [updated[FDMPasswordRecordFormSubmitURLKey] isEqualToString:@""], @"normalized update values stored");
    error = nil;
    NSDictionary *bobConflict = @{FDMPasswordRecordHostnameKey: @"EXAMPLE.COM", FDMPasswordRecordUsernameKey: @"alice-renamed", FDMPasswordRecordPasswordKey: @"x"};
    NSCAssert(![FDMPasswordStore updatePasswordWithID:bob[FDMPasswordRecordIDKey] fields:bobConflict error:&error] && error.code == 5, @"update into another record conflict rejected");
    error = nil;
    NSCAssert(![FDMPasswordStore updatePasswordWithID:@"missing-id" fields:aliceUpdate error:&error] && error.code == 6, @"missing record rejected");
    error = nil;
    NSCAssert(![FDMPasswordStore updatePasswordWithID:@"" fields:aliceUpdate error:&error] && error.code == 6, @"empty id rejected");
    NSCAssert(FDMTestCount() == 3, @"failed updates write nothing");
    // Updating a record without changing its own hostname+username is not a self-conflict.
    error = nil;
    NSDictionary *selfUpdate = @{FDMPasswordRecordHostnameKey: @"example.com", FDMPasswordRecordUsernameKey: @"alice-renamed", FDMPasswordRecordPasswordKey: @"newer"};
    NSCAssert([FDMPasswordStore updatePasswordWithID:aliceID fields:selfUpdate error:&error], @"self update allowed: %@", error);

    // Host that silently ignores writes: store must verify by re-reading and fail.
    FDMFakeRejectWrites = YES;
    error = nil;
    NSCAssert(![FDMPasswordStore addPasswordWithFields:FDMTestFields(@"ignored.example", @"u", @"p") error:&error] && error.code == 7, @"ignored add detected by read-back");
    error = nil;
    NSDictionary *aliceIgnoredUpdate = @{FDMPasswordRecordHostnameKey: @"example.com", FDMPasswordRecordUsernameKey: @"alice-renamed", FDMPasswordRecordPasswordKey: @"not-written"};
    NSCAssert(![FDMPasswordStore updatePasswordWithID:aliceID fields:aliceIgnoredUpdate error:&error] && error.code == 7, @"ignored update detected by read-back");
    FDMFakeRejectWrites = NO;
    NSCAssert(FDMTestCount() == 3, @"rejected writes left three records");

    // Delete keeps unrelated records byte-for-byte; missing id fails.
    error = nil;
    NSCAssert([FDMPasswordStore deletePasswordWithID:bob[FDMPasswordRecordIDKey] error:&error], @"delete succeeds: %@", error);
    all = [FDMPasswordStore allPasswords];
    NSCAssert(all.count == 2, @"one record removed");
    BOOL bobStillThere = NO;
    for (NSDictionary *record in all) if ([record[FDMPasswordRecordIDKey] isEqualToString:bob[FDMPasswordRecordIDKey]]) bobStillThere = YES;
    NSCAssert(!bobStillThere, @"deleted id absent");
    error = nil;
    NSCAssert(![FDMPasswordStore deletePasswordWithID:bob[FDMPasswordRecordIDKey] error:&error] && error.code == 6, @"deleting twice reports missing");
    error = nil;
    NSCAssert(![FDMPasswordStore deletePasswordWithID:@"missing-id" error:&error] && error.code == 6, @"unknown id reports missing");
    NSCAssert(FDMTestCount() == 2, @"failed deletes left two records");

    // UI: list rows mirror store, sorted by host then username.
    FDMPasswordsViewController *list = [[FDMPasswordsViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    NSCAssert(FDMIsOwnedPage(list), @"list uses the native owned-page chrome");
    [list loadViewIfNeeded];
    [list viewWillAppear:NO];
    NSCAssert(list.tableView.numberOfSections == 2, @"records plus clear-all section");
    NSCAssert([list tableView:list.tableView numberOfRowsInSection:0] == 2 && [list tableView:list.tableView numberOfRowsInSection:1] == 1, @"row counts mirror records");
    UITableViewCell *firstCell = [list tableView:list.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
    UITableViewCell *secondCell = [list tableView:list.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:1 inSection:0]];
    NSCAssert([firstCell.accessibilityIdentifier isEqualToString:@"FDMPasswordCell"] && [secondCell.accessibilityIdentifier isEqualToString:@"FDMPasswordCell"], @"record cells use stable identifier");
    NSArray *allNow = [FDMPasswordStore allPasswords];
    NSArray *sorted = [allNow sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [a[@"hostname"] compare:b[@"hostname"]]; }];
    NSCAssert([firstCell.textLabel.text isEqualToString:sorted[0][@"hostname"]] && [firstCell.detailTextLabel.text isEqualToString:sorted[0][@"username"]], @"first row shows hostname and username, never the password");
    NSCAssert(![firstCell.detailTextLabel.text containsString:@"newer"] && ![firstCell.textLabel.text containsString:@"newer"], @"password text is not rendered in the list");
    UITableViewCell *clearCell = [list tableView:list.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:1]];
    NSCAssert([clearCell.accessibilityIdentifier isEqualToString:@"FDMPasswordClearAllCell"] && [clearCell.textLabel.textColor isEqual:UIColor.systemRedColor], @"destructive clear-all row is red and identified");
    UISwipeActionsConfiguration *swipe = [list tableView:list.tableView trailingSwipeActionsConfigurationForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
    NSCAssert(swipe.actions.count == 1 && [swipe.actions.firstObject.title isEqualToString:@"删除"] && swipe.actions.firstObject.style == UIContextualActionStyleDestructive && !swipe.performsFirstActionWithFullSwipe, @"swipe delete requires confirmation");
    NSCAssert([list tableView:list.tableView trailingSwipeActionsConfigurationForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:1]] == nil, @"clear-all row is not swipe-deletable");

    // UI: edit page prefill, reveal requires device authentication, and commit updates the same id.
    FDMPasswordEditViewController *edit = [[FDMPasswordEditViewController alloc] initWithPassword:updated];
    NSCAssert(FDMIsOwnedPage(edit), @"editor uses native owned-page chrome");
    [edit loadViewIfNeeded];
    NSCAssert([edit.title isEqualToString:@"编辑密码"], @"edit title");
    UITextField *hostField = [edit valueForKey:@"hostnameField"];
    UITextField *userField = [edit valueForKey:@"usernameField"];
    UITextField *secretField = [edit valueForKey:@"passwordField"];
    UITextField *formField = [edit valueForKey:@"formSubmitURLField"];
    UITextField *userSelectorField = [edit valueForKey:@"usernameFieldField"];
    UITextField *secretSelectorField = [edit valueForKey:@"passwordFieldField"];
    NSCAssert(hostField && userField && secretField && formField && userSelectorField && secretSelectorField, @"all six fields exist in the editor");
    NSCAssert([hostField.accessibilityIdentifier isEqualToString:@"FDMPasswordHostnameField"] && [secretField.accessibilityIdentifier isEqualToString:@"FDMPasswordSecretField"], @"fields keep stable accessibility identifiers");
    NSCAssert([hostField.text isEqualToString:@"example.com"] && [userField.text isEqualToString:@"alice-renamed"] && [secretField.text isEqualToString:@"new-password"], @"editor prefills saved values");
    NSCAssert(secretField.secureTextEntry, @"password starts masked");
    UIButton *reveal = (UIButton *)secretField.rightView;
    NSCAssert([reveal isKindOfClass:UIButton.class] && [reveal.accessibilityIdentifier isEqualToString:@"FDMPasswordRevealButton"], @"reveal control exists");
    __block NSInteger authCalls = 0;
    __block NSString *authReason = nil;
    __block FDMPasswordAuthCompletion pendingAuth = nil;
    [FDMPasswordAuth setAuthenticationHandlerForTesting:^(NSString *reason, FDMPasswordAuthCompletion completion) {
        authCalls += 1;
        authReason = [reason copy];
        pendingAuth = [completion copy];
    }];
    [reveal sendActionsForControlEvents:UIControlEventTouchUpInside];
    NSCAssert(authCalls == 1 && authReason.length > 0 && pendingAuth != nil, @"revealing requests device authentication with a reason");
    NSCAssert(secretField.secureTextEntry && !reveal.enabled && [secretField.text isEqualToString:@"new-password"], @"password stays masked while verification is pending");
    [reveal sendActionsForControlEvents:UIControlEventTouchUpInside];
    NSCAssert(authCalls == 1, @"repeated taps while pending do not start a second prompt");
    pendingAuth(YES, nil);
    pendingAuth = nil;
    NSCAssert(!secretField.secureTextEntry && reveal.enabled && [secretField.text isEqualToString:@"new-password"], @"successful verification reveals the saved password");
    [reveal sendActionsForControlEvents:UIControlEventTouchUpInside];
    NSCAssert(secretField.secureTextEntry && authCalls == 1 && [secretField.text isEqualToString:@"new-password"], @"hide needs no new prompt and keeps the saved password intact");
    [FDMPasswordAuth setAuthenticationHandlerForTesting:^(NSString *reason, FDMPasswordAuthCompletion completion) {
        (void)reason;
        authCalls += 1;
        NSError *cancelled = [NSError errorWithDomain:LAErrorDomain code:LAErrorUserCancel userInfo:nil];
        completion(NO, cancelled);
    }];
    authCalls = 0;
    [reveal sendActionsForControlEvents:UIControlEventTouchUpInside];
    NSCAssert(authCalls == 1 && secretField.secureTextEntry && reveal.enabled && [secretField.text isEqualToString:@"new-password"], @"cancelled verification keeps the password hidden");
    [FDMPasswordAuth setAuthenticationHandlerForTesting:^(NSString *reason, FDMPasswordAuthCompletion completion) {
        (void)reason;
        authCalls += 1;
        NSError *failed = [NSError errorWithDomain:LAErrorDomain code:LAErrorAuthenticationFailed userInfo:nil];
        completion(NO, failed);
    }];
    authCalls = 0;
    [reveal sendActionsForControlEvents:UIControlEventTouchUpInside];
    NSCAssert(authCalls == 1 && secretField.secureTextEntry && reveal.enabled && [secretField.text isEqualToString:@"new-password"], @"failed verification keeps the password hidden");
    [FDMPasswordAuth setAuthenticationHandlerForTesting:nil];
    userField.text = @"alice-ui";
    secretField.text = @"ui-password";
    formField.text = @" https://example.com/submit ";
    error = nil;
    FDMTestCommit(edit, &error);
    NSCAssert(error == nil, @"editor commit succeeds: %@", error);
    NSDictionary *afterEdit = nil;
    for (NSDictionary *record in [FDMPasswordStore allPasswords]) if ([record[FDMPasswordRecordIDKey] isEqualToString:aliceID]) afterEdit = record;
    NSCAssert([afterEdit[FDMPasswordRecordUsernameKey] isEqualToString:@"alice-ui"] && [afterEdit[FDMPasswordRecordPasswordKey] isEqualToString:@"ui-password"], @"editor saved changed credentials");
    NSCAssert([afterEdit[FDMPasswordRecordFormSubmitURLKey] isEqualToString:@"https://example.com/submit"], @"editor saves optional fields");
    NSCAssert([FDMPasswordStore allPasswords].count == 2, @"editing does not create a duplicate");

    // UI: new password page creates a fresh record; validation error leaves store untouched.
    FDMPasswordEditViewController *add = [[FDMPasswordEditViewController alloc] initWithPassword:nil];
    [add loadViewIfNeeded];
    NSCAssert([add.title isEqualToString:@"添加密码"], @"add title");
    ((UITextField *)[add valueForKey:@"hostnameField"]).text = @"https://New.Example.com/path";
    ((UITextField *)[add valueForKey:@"usernameField"]).text = @"carol";
    ((UITextField *)[add valueForKey:@"passwordField"]).text = @"carol-secret";
    error = nil;
    FDMTestCommit(add, &error);
    NSCAssert(error == nil && FDMTestCount() == 3, @"new record committed through the editor");
    NSDictionary *carol = nil;
    for (NSDictionary *record in [FDMPasswordStore allPasswords]) if ([record[FDMPasswordRecordUsernameKey] isEqualToString:@"carol"]) carol = record;
    NSCAssert([carol[FDMPasswordRecordHostnameKey] isEqualToString:@"new.example.com"] && [carol[FDMPasswordRecordPasswordKey] isEqualToString:@"carol-secret"], @"new record normalized and stored");
    FDMPasswordEditViewController *invalid = [[FDMPasswordEditViewController alloc] initWithPassword:nil];
    [invalid loadViewIfNeeded];
    ((UITextField *)[invalid valueForKey:@"usernameField"]).text = @"nohost";
    ((UITextField *)[invalid valueForKey:@"passwordField"]).text = @"x";
    error = nil;
    FDMTestCommit(invalid, &error);
    NSCAssert(error && [error.domain isEqualToString:FDMPasswordStoreErrorDomain] && FDMTestCount() == 3, @"invalid editor input rejected without writing");

    // Clear all removes the suite key and shows the empty state.
    error = nil;
    NSCAssert([FDMPasswordStore clearAllPasswordsWithError:&error], @"clear all succeeds: %@", error);
    NSCAssert([FDMTestDefaults() objectForKey:FDMFakeKey] == nil && FDMTestCount() == 0, @"suite key removed");
    [list viewWillAppear:NO];
    NSCAssert(list.tableView.numberOfSections == 1 && [list tableView:list.tableView numberOfRowsInSection:0] == 1, @"empty list collapses to one status row");
    UITableViewCell *emptyCell = [list tableView:list.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
    NSCAssert([emptyCell.accessibilityIdentifier isEqualToString:@"FDMPasswordEmptyCell"], @"empty-state cell identified");
    error = nil;
    NSCAssert([FDMPasswordStore clearAllPasswordsWithError:&error], @"clearing an already empty store is idempotent");
    error = nil;
    NSCAssert(![FDMPasswordStore deletePasswordWithID:aliceID error:&error] && error.code == 6, @"delete after clear reports missing");
    FDMTestResetStore();
    NSLog(@"password regression PASS (host PasswordManager fixture over the shared suite; not a Focus device run)");
}
