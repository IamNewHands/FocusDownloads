"""Source contracts for the saved-password manager; UIKit behavior runs in the CI fixture."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


class PasswordManagerContracts(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.store = (ROOT / "src/FDMPasswordStore.m").read_text(encoding="utf-8")
        cls.store_h = (ROOT / "src/FDMPasswordStore.h").read_text(encoding="utf-8")
        cls.auth = (ROOT / "src/FDMPasswordAuth.m").read_text(encoding="utf-8")
        cls.ui = (ROOT / "src/FDMPasswordsViewController.m").read_text(encoding="utf-8")
        cls.host = (ROOT / "src/FocusDM.m").read_text(encoding="utf-8")
        cls.navigation = (ROOT / "src/FDMPageNavigation.m").read_text(encoding="utf-8")
        cls.header = (ROOT / "src/FDMNativePages.h").read_text(encoding="utf-8")
        cls.app = (ROOT / "tests/icons_app_main.m").read_text(encoding="utf-8")
        cls.runner = (ROOT / "tests/run_icons_simulator.py").read_text(encoding="utf-8")

    def test_store_uses_the_host_suite_and_key(self):
        self.assertIn('@"com.focus.passwordmanager"', self.store)
        self.assertIn('@"saved_passwords_data"', self.store)
        self.assertNotIn("SecItem", self.store)

    def test_store_uses_public_host_manager_and_verifies_readback(self):
        for selector in ("sharedInstance", "getAllSavedPasswords", "saveNewPassword:", "updatePassword:", "clearAllPasswords"):
            self.assertIn(f'@"{selector}"', self.store)
        self.assertIn("if (!saved || !FDMPasswordFieldsEqual(saved, clean))", self.store)
        self.assertEqual(self.store.count("FDMPasswordFieldsEqual(saved, clean)"), 2)
        self.assertIn("[defaults removeObjectForKey:FDMPasswordDefaultsKey];", self.store)
        self.assertIn("[defaults synchronize];", self.store)
        # Update keeps the original passwordId and delete preserves unrelated raw dictionaries.
        self.assertIn('FDMPasswordSetString(model, @"setPasswordId:", passwordID)', self.store)
        self.assertIn("[kept addObject:item];", self.store)

    def test_password_is_never_trimmed_or_logged(self):
        self.assertIn("FDMPasswordRecordPasswordKey: password,", self.store)
        self.assertNotIn("password = FDMPasswordTrim", self.store)
        for source in (self.store, self.auth, self.ui):
            self.assertNotIn("NSLog", source)
            self.assertNotIn("os_log", source)
        self.assertIn("FDMPasswordRecordPasswordKey: _passwordField.text ?: @\"\"", self.ui)

    def test_ui_exposes_view_add_edit_delete_and_clear_all(self):
        for identifier in ("FDMPasswordsTable", "FDMPasswordAddButton", "FDMPasswordCell", "FDMPasswordEmptyCell",
                           "FDMPasswordClearAllCell", "FDMPasswordEditTable", "FDMPasswordSaveButton",
                           "FDMPasswordHostnameField", "FDMPasswordUsernameField", "FDMPasswordSecretField",
                           "FDMPasswordRevealButton", "FDMPasswordFormSubmitURLField",
                           "FDMPasswordUsernameSelectorField", "FDMPasswordPasswordSelectorField"):
            self.assertIn(identifier, self.ui)
        self.assertIn('alertControllerWithTitle:@"删除保存的密码？"', self.ui)
        self.assertIn('alertControllerWithTitle:@"清除所有保存的密码？"', self.ui)
        self.assertIn("FDMPasswordStore deletePasswordWithID:passwordID error:&error", self.ui)
        self.assertIn("FDMPasswordStore clearAllPasswordsWithError:&error", self.ui)
        self.assertIn("FDMPasswordStore addPasswordWithFields:fields error:error", self.ui)
        self.assertIn("FDMPasswordStore updatePasswordWithID:_passwordID fields:fields error:error", self.ui)
        # The list cell shows only hostname and username; the secret stays in the editor.
        cell = self.ui.split('- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {', 1)[1]
        list_part = cell.split('if (indexPath.section == 1)', 1)[0] + cell.split('if (!_available || _passwords.count == 0)', 1)[1].split('@end', 1)[0]
        self.assertNotIn("FDMPasswordRecordPasswordKey", list_part)

    def test_reveal_requires_device_authentication(self):
        self.assertIn("LAPolicyDeviceOwnerAuthentication", self.auth)
        self.assertNotIn("LAPolicyDeviceOwnerAuthenticationWithBiometrics", self.auth)
        self.assertIn("canEvaluatePolicy:", self.auth)
        self.assertIn("localizedReason:reason reply:", self.auth)
        self.assertIn("dispatch_async(dispatch_get_main_queue()", self.auth)
        self.assertIn("#import <LocalAuthentication/LocalAuthentication.h>", self.auth)
        self.assertIn("#ifdef FDM_TESTING", self.auth)
        self.assertIn("FDMPasswordAuth authenticateWithReason:", self.ui)
        self.assertIn("FDMPasswordAuthIsCancellation(error)", self.ui)
        self.assertIn("finishAuthenticationWithSuccess:", self.ui)
        self.assertIn("_authenticationInProgress", self.ui)
        for relative in (".github/workflows/build.yml", "tests/run_icons_simulator.py", "tests/run_navigation_simulator.py"):
            self.assertIn("LocalAuthentication", (ROOT / relative).read_text(encoding="utf-8"))

    def test_settings_row_and_native_navigation_are_wired(self):
        self.assertIn('FDMPasswordsLink = @"focusdm://passwords"', self.host)
        self.assertIn('@{@"title": @"密码管理", @"link": FDMPasswordsLink}', self.host)
        self.assertIn("[link isEqual:FDMPasswordsLink]", self.host)
        self.assertIn("return [[FDMPasswordsViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];", self.host)
        for name in ("FDMPasswordsViewController", "FDMPasswordEditViewController"):
            self.assertIn(f"@interface {name} : UITableViewController", self.header)
            self.assertIn(f"[page isKindOfClass:{name}.class]", self.navigation)

    def test_regression_fixture_is_registered(self):
        self.assertIn("FDMRunPasswordRegressionTests();", self.app)
        self.assertIn("tests/password_regression.m", self.runner)
        fixture = (ROOT / "tests/password_regression.m").read_text(encoding="utf-8")
        for token in ("@interface PasswordManager", "@interface PasswordModel", "FDMPasswordStore addPasswordWithFields",
                      "FDMPasswordStore updatePasswordWithID", "FDMPasswordStore deletePasswordWithID",
                      "FDMPasswordStore clearAllPasswordsWithError", "FDMFakeRejectWrites", "FDMPasswordRevealButton",
                      "FDMPasswordAuth setAuthenticationHandlerForTesting"):
            self.assertIn(token, fixture)


if __name__ == "__main__":
    unittest.main()
