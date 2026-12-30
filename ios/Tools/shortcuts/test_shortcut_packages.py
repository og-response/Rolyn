import copy
import hashlib
import importlib.util
import plistlib
import tempfile
import unittest
from pathlib import Path
from shortcut_package import BUNDLE_ID, validate_package


def builder(name):
    path = Path(__file__).with_name(name)
    spec = importlib.util.spec_from_file_location(path.stem.replace('-', '_'), path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


CARD = builder('build-shortcut.py')
WALLET = builder('build-wallet-shortcut.py')
BANK = builder('build-bank-shortcut.py')


class ShortcutPackageValidationTests(unittest.TestCase):
    def test_sources_target_the_installed_app(self):
        for module in (CARD, WALLET, BANK):
            module.validate(plistlib.loads(module.SOURCE.read_bytes()))

    def test_wrong_app_descriptor_is_rejected(self):
        for module in (CARD, WALLET, BANK):
            workflow = plistlib.loads(module.SOURCE.read_bytes())
            action = next(action for action in workflow['WFWorkflowActions']
                          if 'AppIntentDescriptor' in action['WFWorkflowActionParameters'])
            action['WFWorkflowActionParameters']['AppIntentDescriptor']['BundleIdentifier'] = 'com.ostinos.rolyn'
            with self.assertRaisesRegex(ValueError, 'bundle identifier'):
                module.validate(workflow)

    def test_wallet_trigger_must_watch_wallet(self):
        workflow = plistlib.loads(WALLET.SOURCE.read_bytes())
        workflow['WFWorkflowTriggers'][0]['WFTriggerSerializedParameters']['SelectedApps']['BundleIdentifier'] = 'other.app'
        with self.assertRaisesRegex(ValueError, 'watch Wallet'):
            WALLET.validate(workflow)

    def test_wallet_amount_cannot_be_notification_title(self):
        workflow = plistlib.loads(WALLET.SOURCE.read_bytes())
        value = workflow['WFWorkflowActions'][0]['WFWorkflowActionParameters']['amount']['Value']
        value['attachmentsByRange']['{0, 1}']['Aggrandizements'][0]['PropertyName'] = 'Title'
        with self.assertRaisesRegex(ValueError, 'notification Body'):
            WALLET.validate(workflow)

    def test_card_currency_must_extract_currency_code(self):
        workflow = plistlib.loads(CARD.SOURCE.read_bytes())
        action = next(a for a in workflow['WFWorkflowActions']
                      if a['WFWorkflowActionIdentifier'] == f'{BUNDLE_ID}.LogExpenseIntent')
        action['WFWorkflowActionParameters']['currency'] = copy.deepcopy(action['WFWorkflowActionParameters']['amount'])
        with self.assertRaisesRegex(ValueError, 'Currency Code'):
            CARD.validate(workflow)

    def test_stale_sources_changed_signed_bytes_and_wrong_team_fail(self):
        with tempfile.TemporaryDirectory(prefix='shortcut-validation-') as directory:
            source = Path(directory) / 'source.plist'
            output = Path(directory) / 'Rolyn Wallet.shortcut'
            source.write_bytes(b'source')
            output.write_bytes(b'AEA1' + bytes(32))
            record = {
                'source_sha256': hashlib.sha256(source.read_bytes()).hexdigest(),
                'signed_sha256': hashlib.sha256(output.read_bytes()).hexdigest(),
                'bundle_identifier': BUNDLE_ID,
                'team_identifier': 'ABCDEFGHIJ',
            }
            manifest = {'packages': {output.name: record}}
            validate_package(source, output, manifest, 'ABCDEFGHIJ')
            with self.assertRaisesRegex(ValueError, 'Wrong signing team'):
                validate_package(source, output, manifest, '1234567890')
            source.write_bytes(b'changed source')
            with self.assertRaisesRegex(ValueError, 'Source changed'):
                validate_package(source, output, manifest)
            source.write_bytes(b'source')
            output.write_bytes(b'AEA1' + bytes(33))
            with self.assertRaisesRegex(ValueError, 'Signed package changed'):
                validate_package(source, output, manifest)

    def test_missing_package_and_unsigned_file_fail(self):
        with tempfile.TemporaryDirectory(prefix='shortcut-validation-') as directory:
            source = Path(directory) / 'source.plist'
            output = Path(directory) / 'Rolyn Wallet.shortcut'
            source.write_bytes(b'source')
            with self.assertRaisesRegex(ValueError, 'Missing signed shortcut'):
                validate_package(source, output, {})
            for data in (b'AEA1', b'<?xml version="1.0"?>'):
                output.write_bytes(data)
                with self.assertRaisesRegex(ValueError, 'signed AEA'):
                    validate_package(source, output, {})


class BankShortcutTests(unittest.TestCase):
    def test_bank_is_left_for_the_user_to_choose(self):
        workflow = plistlib.loads(BANK.SOURCE.read_bytes())
        workflow['WFWorkflowTriggers'][0]['WFTriggerSerializedParameters']['SelectedApps'] = {'BundleIdentifier': 'pl.mbank'}
        with self.assertRaisesRegex(ValueError, 'choose their bank'):
            BANK.validate(workflow)

    def test_every_notification_field_reaches_rolyn(self):
        workflow = plistlib.loads(BANK.SOURCE.read_bytes())
        attachment = workflow['WFWorkflowActions'][0]['WFWorkflowActionParameters']['notificationBody']['Value']['attachmentsByRange']['{0, 1}']
        attachment['Aggrandizements'][0]['PropertyName'] = 'Title'
        with self.assertRaisesRegex(ValueError, 'notificationBody must extract notification Body'):
            BANK.validate(workflow)


if __name__ == '__main__':
    unittest.main()
