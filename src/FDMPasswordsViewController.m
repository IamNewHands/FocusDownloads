#import "FDMNativePages.h"
#import "FDMPasswordAuth.h"
#import "FDMPasswordStore.h"
#import "FDMCommon.h"
#import "FDMPageNavigation.h"
#import <LocalAuthentication/LocalAuthentication.h>

static NSString *FDMPasswordTrimmedText(UITextField *field) {
    return [(field.text ?: @"") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static BOOL FDMPasswordAuthIsCancellation(NSError *error) {
    if (![error.domain isEqualToString:LAErrorDomain]) return NO;
    return error.code == LAErrorUserCancel || error.code == LAErrorSystemCancel || error.code == LAErrorAppCancel;
}

static NSString *FDMPasswordAuthFailureMessage(NSError *error) {
    if ([error.domain isEqualToString:LAErrorDomain]) {
        switch (error.code) {
            case LAErrorPasscodeNotSet: return @"请先在系统设置中为设备设置密码。";
            case LAErrorBiometryNotAvailable:
            case LAErrorBiometryNotEnrolled: return @"设备未启用 Face ID 或触控 ID，请使用设备密码验证。";
            case LAErrorBiometryLockout: return @"生物识别已锁定，请使用设备密码验证。";
            case LAErrorAuthenticationFailed: return @"身份验证失败，密码仍保持隐藏。";
            default: break;
        }
    }
    return error.localizedDescription.length ? error.localizedDescription : @"身份验证失败，密码仍保持隐藏。";
}

#pragma mark - editable field cell

@interface FDMPasswordFieldCell : UITableViewCell
- (void)configureWithField:(UITextField *)field;
@end

@implementation FDMPasswordFieldCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    }
    return self;
}
- (void)configureWithField:(UITextField *)field {
    [field removeFromSuperview];
    field.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:field];
    [NSLayoutConstraint activateConstraints:@[
        [field.leadingAnchor constraintEqualToAnchor:self.contentView.layoutMarginsGuide.leadingAnchor],
        [field.trailingAnchor constraintEqualToAnchor:self.contentView.layoutMarginsGuide.trailingAnchor],
        [field.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:11],
        [field.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-11],
        [field.heightAnchor constraintGreaterThanOrEqualToConstant:24],
    ]];
}
@end

#pragma mark - saved passwords list

@interface FDMPasswordsViewController ()
@end

@implementation FDMPasswordsViewController {
    NSArray<NSDictionary<NSString *, NSString *> *> *_passwords;
    BOOL _available;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"密码管理";
    FDMPrepareOwnedPage(self);
    self.tableView.accessibilityIdentifier = @"FDMPasswordsTable";
    UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(addTapped)];
    add.accessibilityIdentifier = @"FDMPasswordAddButton";
    add.accessibilityLabel = @"添加密码";
    self.navigationItem.rightBarButtonItem = add;
    _passwords = @[];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    FDMPrepareOwnedPage(self);
    [self.navigationController setNavigationBarHidden:NO animated:animated];
    [self reloadPasswords];
}

- (void)reloadPasswords {
    _available = FDMPasswordStore.isAvailable;
    NSArray<NSDictionary<NSString *, NSString *> *> *all = _available ? ([FDMPasswordStore allPasswords] ?: @[]) : @[];
    _passwords = [all sortedArrayUsingComparator:^NSComparisonResult(NSDictionary<NSString *, NSString *> *a, NSDictionary<NSString *, NSString *> *b) {
        NSString *hostA = FDMString(a[FDMPasswordRecordHostnameKey]) ?: @"";
        NSString *hostB = FDMString(b[FDMPasswordRecordHostnameKey]) ?: @"";
        NSComparisonResult host = [hostA caseInsensitiveCompare:hostB];
        if (host != NSOrderedSame) return host;
        NSString *userA = FDMString(a[FDMPasswordRecordUsernameKey]) ?: @"";
        NSString *userB = FDMString(b[FDMPasswordRecordUsernameKey]) ?: @"";
        NSComparisonResult user = [userA compare:userB];
        if (user != NSOrderedSame) return user;
        NSString *idA = FDMString(a[FDMPasswordRecordIDKey]) ?: @"";
        NSString *idB = FDMString(b[FDMPasswordRecordIDKey]) ?: @"";
        return [idA compare:idB];
    }];
    self.navigationItem.rightBarButtonItem.enabled = _available;
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return (_available && _passwords.count > 0) ? 2 : 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 1) return 1;
    return (_available && _passwords.count > 0) ? (NSInteger)_passwords.count : 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 1) return nil;
    if (!_available) return @"无法读取";
    if (_passwords.count == 0) return @"已保存的密码";
    return [NSString stringWithFormat:@"已保存的密码（%lu）", (unsigned long)_passwords.count];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 1) return @"清除后无法恢复，也不会更改网页设置中的“自动保存密码”开关。";
    if (!_available) return @"当前 Focus 版本未提供密码管理接口，无法读取或修改保存的密码。";
    if (_passwords.count == 0) return @"还没有保存的密码。点击右上角 + 手工添加，或在网页中保存密码后回到这里管理。";
    return @"点击条目可查看或修改密码与输入框信息，左滑可删除。密码仅保存在本机应用数据中，不会随数据备份导出，且未加密存储，请仅在信任的设备上使用。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 1) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"clear"];
        if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"clear"];
        cell.textLabel.text = @"清除所有保存的密码";
        cell.textLabel.textColor = UIColor.systemRedColor;
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.accessoryType = UITableViewCellAccessoryNone;
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        cell.accessibilityIdentifier = @"FDMPasswordClearAllCell";
        return cell;
    }
    if (!_available || _passwords.count == 0) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"status"];
        if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"status"];
        cell.textLabel.text = _available ? @"还没有保存的密码" : @"无法读取保存的密码";
        cell.textLabel.textColor = UIColor.labelColor;
        cell.detailTextLabel.text = _available ? @"点击右上角 + 手工添加" : @"当前 Focus 版本未提供密码管理接口";
        cell.detailTextLabel.numberOfLines = 0;
        cell.accessoryType = UITableViewCellAccessoryNone;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.accessibilityIdentifier = @"FDMPasswordEmptyCell";
        return cell;
    }
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"password"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"password"];
    NSDictionary<NSString *, NSString *> *record = _passwords[indexPath.row];
    cell.textLabel.text = FDMString(record[FDMPasswordRecordHostnameKey]) ?: @"";
    cell.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    cell.textLabel.textColor = UIColor.labelColor;
    cell.detailTextLabel.text = FDMString(record[FDMPasswordRecordUsernameKey]) ?: @"";
    cell.detailTextLabel.numberOfLines = 1;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.accessibilityIdentifier = @"FDMPasswordCell";
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1) { [self confirmClearAll]; return; }
    if (!_available || indexPath.row >= (NSInteger)_passwords.count) return;
    FDMPasswordEditViewController *page = [[FDMPasswordEditViewController alloc] initWithPassword:_passwords[indexPath.row]];
    FDMShowOwnedPage(self, page);
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section != 0 || !_available || indexPath.row >= (NSInteger)_passwords.count) return nil;
    NSDictionary<NSString *, NSString *> *record = _passwords[indexPath.row];
    __weak typeof(self) weakSelf = self;
    UIContextualAction *delete = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"删除"
        handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
            (void)action;
            (void)view;
            done(YES);
            [weakSelf confirmDeleteRecord:record];
        }];
    UISwipeActionsConfiguration *configuration = [UISwipeActionsConfiguration configurationWithActions:@[delete]];
    configuration.performsFirstActionWithFullSwipe = NO;
    return configuration;
}

- (void)addTapped {
    FDMPasswordEditViewController *page = [[FDMPasswordEditViewController alloc] initWithPassword:nil];
    FDMShowOwnedPage(self, page);
}

- (void)confirmDeleteRecord:(NSDictionary<NSString *, NSString *> *)record {
    NSString *passwordID = FDMString(record[FDMPasswordRecordIDKey]);
    if (!passwordID.length) return;
    NSString *hostname = FDMString(record[FDMPasswordRecordHostnameKey]) ?: @"";
    NSString *username = FDMString(record[FDMPasswordRecordUsernameKey]) ?: @"";
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"删除保存的密码？"
        message:[NSString stringWithFormat:@"将删除 %@ 的用户名 %@。此操作无法撤销。", hostname, username]
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        (void)action;
        typeof(self) owner = weakSelf;
        if (!owner) return;
        NSError *error = nil;
        if ([FDMPasswordStore deletePasswordWithID:passwordID error:&error]) [owner reloadPasswords];
        else [owner showError:error title:@"删除失败"];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)confirmClearAll {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"清除所有保存的密码？"
        message:[NSString stringWithFormat:@"将删除全部 %lu 条记录，且无法恢复。此操作不会更改网页设置中的“自动保存密码”开关。", (unsigned long)_passwords.count]
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"清除所有" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        (void)action;
        typeof(self) owner = weakSelf;
        if (!owner) return;
        NSError *error = nil;
        if ([FDMPasswordStore clearAllPasswordsWithError:&error]) [owner reloadPasswords];
        else [owner showError:error title:@"清除失败"];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)showError:(NSError *)error title:(NSString *)title {
    if (!error) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

#pragma mark - add / edit password

@interface FDMPasswordEditViewController () <UITextFieldDelegate>
- (BOOL)commitPasswordWithError:(NSError * _Nullable * _Nullable)error;
- (void)finishAuthenticationWithSuccess:(BOOL)success error:(NSError *)error;
@end

@implementation FDMPasswordEditViewController {
    NSDictionary<NSString *, NSString *> *_existing;
    NSString *_passwordID;
    UITextField *_hostnameField;
    UITextField *_usernameField;
    UITextField *_passwordField;
    UITextField *_formSubmitURLField;
    UITextField *_usernameFieldField;
    UITextField *_passwordFieldField;
    UIButton *_revealButton;
    BOOL _passwordVisible;
    BOOL _authenticationInProgress;
}

- (instancetype)initWithPassword:(NSDictionary<NSString *, NSString *> *)password {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _existing = [password copy] ?: @{};
        _passwordID = [FDMString(_existing[FDMPasswordRecordIDKey]) copy];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = _passwordID.length ? @"编辑密码" : @"添加密码";
    FDMPrepareOwnedPage(self);
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.tableView.accessibilityIdentifier = @"FDMPasswordEditTable";
    UIBarButtonItem *save = [[UIBarButtonItem alloc] initWithTitle:@"保存" style:UIBarButtonItemStyleDone target:self action:@selector(save)];
    save.accessibilityIdentifier = @"FDMPasswordSaveButton";
    self.navigationItem.rightBarButtonItem = save;
    [self buildFields];
}

- (UITextField *)fieldWithPlaceholder:(NSString *)placeholder identifier:(NSString *)identifier label:(NSString *)label value:(NSString *)value {
    UITextField *field = [[UITextField alloc] init];
    field.placeholder = placeholder;
    field.text = value ?: @"";
    field.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    field.adjustsFontForContentSizeCategory = YES;
    field.textColor = UIColor.labelColor;
    field.clearButtonMode = UITextFieldViewModeWhileEditing;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    field.spellCheckingType = UITextSpellCheckingTypeNo;
    field.smartQuotesType = UITextSmartQuotesTypeNo;
    field.smartDashesType = UITextSmartDashesTypeNo;
    field.returnKeyType = UIReturnKeyDone;
    field.accessibilityIdentifier = identifier;
    field.accessibilityLabel = label;
    field.delegate = self;
    return field;
}

- (void)buildFields {
    _hostnameField = [self fieldWithPlaceholder:@"网站主机名或网址（必填）" identifier:@"FDMPasswordHostnameField" label:@"网站主机名或网址" value:FDMString(_existing[FDMPasswordRecordHostnameKey]) ?: @""];
    _hostnameField.keyboardType = UIKeyboardTypeURL;
    _hostnameField.textContentType = UITextContentTypeURL;
    _usernameField = [self fieldWithPlaceholder:@"用户名（必填）" identifier:@"FDMPasswordUsernameField" label:@"用户名" value:FDMString(_existing[FDMPasswordRecordUsernameKey]) ?: @""];
    _passwordField = [self fieldWithPlaceholder:@"密码（必填）" identifier:@"FDMPasswordSecretField" label:@"密码" value:FDMString(_existing[FDMPasswordRecordPasswordKey]) ?: @""];
    _passwordField.secureTextEntry = !_passwordVisible;
    _revealButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _revealButton.frame = CGRectMake(0, 0, 52, 32);
    _revealButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    _revealButton.accessibilityIdentifier = @"FDMPasswordRevealButton";
    [_revealButton addTarget:self action:@selector(togglePasswordVisibility) forControlEvents:UIControlEventTouchUpInside];
    _revealButton.accessibilityHint = @"显示前需要验证设备密码或生物识别";
    _passwordField.rightView = _revealButton;
    _passwordField.rightViewMode = UITextFieldViewModeAlways;
    [self updateRevealButton];
    _formSubmitURLField = [self fieldWithPlaceholder:@"表单提交地址（可选）" identifier:@"FDMPasswordFormSubmitURLField" label:@"表单提交地址" value:FDMString(_existing[FDMPasswordRecordFormSubmitURLKey]) ?: @""];
    _formSubmitURLField.keyboardType = UIKeyboardTypeURL;
    _usernameFieldField = [self fieldWithPlaceholder:@"用户名输入框 name / id（可选）" identifier:@"FDMPasswordUsernameSelectorField" label:@"用户名输入框 name 或 id" value:FDMString(_existing[FDMPasswordRecordUsernameFieldKey]) ?: @""];
    _passwordFieldField = [self fieldWithPlaceholder:@"密码输入框 name / id（可选）" identifier:@"FDMPasswordPasswordSelectorField" label:@"密码输入框 name 或 id" value:FDMString(_existing[FDMPasswordRecordPasswordFieldKey]) ?: @""];
}

- (void)updateRevealButton {
    [_revealButton setTitle:(_passwordVisible ? @"隐藏" : @"显示") forState:UIControlStateNormal];
    _revealButton.accessibilityLabel = _passwordVisible ? @"隐藏密码" : @"显示密码";
    _revealButton.accessibilityHint = _passwordVisible ? nil : @"显示前需要验证设备密码或生物识别";
}

- (void)setPasswordVisible:(BOOL)visible {
    _passwordVisible = visible;
    NSString *text = _passwordField.text ?: @"";
    _passwordField.secureTextEntry = !_passwordVisible;
    // Reassigning avoids UIKit dropping the existing value after a secure-entry toggle.
    if (text.length) {
        _passwordField.text = @"";
        _passwordField.text = text;
    }
    [self updateRevealButton];
}

- (void)togglePasswordVisibility {
    if (_passwordVisible) {
        [self setPasswordVisible:NO];
        return;
    }
    if (_authenticationInProgress) return;
    _authenticationInProgress = YES;
    _revealButton.enabled = NO;
    __weak typeof(self) weakSelf = self;
    [FDMPasswordAuth authenticateWithReason:@"验证身份以显示已保存的密码" completion:^(BOOL success, NSError *error) {
        typeof(self) owner = weakSelf;
        if (!owner) return;
        [owner finishAuthenticationWithSuccess:success error:error];
    }];
}

- (void)finishAuthenticationWithSuccess:(BOOL)success error:(NSError *)error {
    _authenticationInProgress = NO;
    _revealButton.enabled = YES;
    if (success) {
        [self setPasswordVisible:YES];
        return;
    }
    if (FDMPasswordAuthIsCancellation(error)) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"无法验证身份" message:FDMPasswordAuthFailureMessage(error) preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    if (self.view.window) [self presentViewController:alert animated:YES completion:nil];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (UITextField *)fieldForIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) {
        if (indexPath.row == 0) return _hostnameField;
        if (indexPath.row == 1) return _usernameField;
        if (indexPath.row == 2) return _passwordField;
        return nil;
    }
    if (indexPath.row == 0) return _formSubmitURLField;
    if (indexPath.row == 1) return _usernameFieldField;
    if (indexPath.row == 2) return _passwordFieldField;
    return nil;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 3; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"网站与账号" : @"高级（可选）";
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"保存后，网页下次请求自动填充时即可使用。显示密码前需验证设备密码或生物识别。";
    return @"通常留空即可。若自动填充未命中网页输入框，可填写表单提交地址，或输入框的 name / id 选择器。";
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    FDMPasswordFieldCell *cell = [[FDMPasswordFieldCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    UITextField *field = [self fieldForIndexPath:indexPath];
    if (field) [cell configureWithField:field];
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [[self fieldForIndexPath:indexPath] becomeFirstResponder];
}

- (BOOL)commitPasswordWithError:(NSError * _Nullable * _Nullable)error {
    NSDictionary<NSString *, NSString *> *fields = @{
        FDMPasswordRecordHostnameKey: _hostnameField.text ?: @"",
        FDMPasswordRecordUsernameKey: _usernameField.text ?: @"",
        FDMPasswordRecordPasswordKey: _passwordField.text ?: @"",
        FDMPasswordRecordFormSubmitURLKey: FDMPasswordTrimmedText(_formSubmitURLField),
        FDMPasswordRecordUsernameFieldKey: FDMPasswordTrimmedText(_usernameFieldField),
        FDMPasswordRecordPasswordFieldKey: FDMPasswordTrimmedText(_passwordFieldField),
    };
    if (_passwordID.length) return [FDMPasswordStore updatePasswordWithID:_passwordID fields:fields error:error];
    return [FDMPasswordStore addPasswordWithFields:fields error:error];
}

- (void)save {
    [self.view endEditing:YES];
    NSError *error = nil;
    if (![self commitPasswordWithError:&error]) {
        if (!error) error = [NSError errorWithDomain:FDMPasswordStoreErrorDomain code:0 userInfo:@{NSLocalizedDescriptionKey: @"保存失败。"}];
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"保存失败" message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    if (self.navigationController) [self.navigationController popViewControllerAnimated:YES];
    else [self dismissViewControllerAnimated:YES completion:nil];
}

@end
