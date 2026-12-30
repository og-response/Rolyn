import importlib.util
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

VALIDATOR = Path(__file__).with_name('verify-cloudkit-schema.py')
spec = importlib.util.spec_from_file_location('verify_cloudkit_schema', VALIDATOR)
validator = importlib.util.module_from_spec(spec)
spec.loader.exec_module(validator)

SWIFTDATA_SCHEMA = '''
DEFINE SCHEMA
    RECORD TYPE CD_SharedMigrationRecord (
        CD_id STRING,
        CD_sharedID STRING,
        CD_zoneName STRING,
        CD_ownerName STRING,
        CD_timeZone STRING,
        CD_ready INT64,
        CD_backup BYTES QUERYABLE SORTABLE,
        CD_backup_ckAsset ASSET
    );
    RECORD TYPE CD_SubscriptionRecord (
        CD_id STRING,
        CD_workspaceId STRING,
        CD_name STRING,
        CD_amountMinor INT64,
        CD_currencyCode STRING,
        CD_currencyExponent INT64,
        CD_cadence STRING,
        CD_nextChargeDate TIMESTAMP,
        CD_colorHex INT64,
        CD_imageData BYTES QUERYABLE SORTABLE,
        CD_imageData_ckAsset ASSET
    );
    RECORD TYPE CD_CategoryRecord (
        CD_groupId STRING,
        CD_groupName STRING,
        CD_groupIcon STRING,
        CD_groupColorHex INT64
    );
    RECORD TYPE CD_TransactionRecord (
        CD_receivedMinor INT64,
        CD_receivedCurrencyCode STRING,
        CD_receivedCurrencyExponent INT64
    );
    RECORD TYPE CD_BudgetRecord (
        CD_rolloverSince TIMESTAMP,
        CD_rolloverBaseMinor INT64
    );
    RECORD TYPE CD_GoalRecord (
        CD_id STRING,
        CD_workspaceId STRING,
        CD_name STRING,
        CD_icon STRING,
        CD_colorHex INT64,
        CD_targetMinor INT64,
        CD_currencyCode STRING,
        CD_currencyExponent INT64,
        CD_deadline TIMESTAMP,
        CD_monthlyMinor INT64,
        CD_reminderDay INT64,
        CD_createdAt TIMESTAMP
    );
    RECORD TYPE CD_GoalEntryRecord (
        CD_id STRING,
        CD_goalId STRING,
        CD_workspaceId STRING,
        CD_amountMinor INT64,
        CD_date TIMESTAMP
    );
    RECORD TYPE CD_QuickTemplateRecord (
        CD_id STRING,
        CD_workspaceId STRING,
        CD_name STRING,
        CD_amountMinor INT64,
        CD_currencyCode STRING,
        CD_currencyExponent INT64,
        CD_accountId STRING,
        CD_categoryId STRING,
        CD_subcategoryId STRING,
        CD_createdAt TIMESTAMP
    );
    RECORD TYPE RolynSharedEntityV1 (
        envelope ASSET,
        schemaVersion INT64
    );
    RECORD TYPE "cloudkit.share" (
        timeZone STRING
    );
'''


class CloudKitSchemaValidationTests(unittest.TestCase):
    def test_generated_bytes_with_asset_companions_are_supported(self):
        self.assertEqual(validator.check(SWIFTDATA_SCHEMA), [])

    def test_direct_assets_without_companions_remain_supported(self):
        source = SWIFTDATA_SCHEMA
        for field in ('CD_backup', 'CD_imageData'):
            source = source.replace(f'{field} BYTES QUERYABLE SORTABLE,\n        {field}_ckAsset ASSET',
                                    f'{field} ASSET')
        self.assertEqual(validator.check(source), [])

    def test_direct_asset_and_generated_companion_can_coexist(self):
        source = SWIFTDATA_SCHEMA.replace('CD_backup BYTES QUERYABLE SORTABLE,\n        CD_backup_ckAsset ASSET',
                                         'CD_backup ASSET')
        self.assertEqual(validator.check(source), [])

    def test_bytes_require_an_asset_companion(self):
        for record, field in [('CD_SharedMigrationRecord', 'CD_backup'),
                              ('CD_SubscriptionRecord', 'CD_imageData')]:
            with self.subTest(field=field):
                source = SWIFTDATA_SCHEMA.replace(f',\n        {field}_ckAsset ASSET', '')
                errors = validator.check(source)
                self.assertEqual(len(errors), 1)
                self.assertTrue(errors[0].startswith(f'{record}.{field}:'))
                self.assertIn(f'{field}_ckAsset missing', errors[0])

    def test_companion_must_be_an_asset(self):
        for field in ('CD_backup', 'CD_imageData'):
            for wrong_kind in ('BYTES', 'STRING', 'INT64'):
                with self.subTest(field=field, kind=wrong_kind):
                    source = SWIFTDATA_SCHEMA.replace(f'{field}_ckAsset ASSET', f'{field}_ckAsset {wrong_kind}')
                    errors = validator.check(source)
                    self.assertEqual(len(errors), 1)
                    self.assertIn(f'{field}_ckAsset {wrong_kind}', errors[0])

    def test_asset_companion_cannot_replace_a_missing_primary_field(self):
        for field in ('CD_backup', 'CD_imageData'):
            with self.subTest(field=field):
                source = SWIFTDATA_SCHEMA.replace(f'        {field} BYTES QUERYABLE SORTABLE,\n', '')
                errors = validator.check(source)
                self.assertEqual(len(errors), 1)
                self.assertIn('found missing', errors[0])

    def test_asset_companion_does_not_allow_wrong_primary_type(self):
        for field in ('CD_backup', 'CD_imageData'):
            with self.subTest(field=field):
                source = SWIFTDATA_SCHEMA.replace(f'{field} BYTES QUERYABLE SORTABLE', f'{field} STRING')
                errors = validator.check(source)
                self.assertEqual(len(errors), 1)
                self.assertIn('found STRING', errors[0])

    def test_shared_envelope_stays_a_direct_asset(self):
        source = SWIFTDATA_SCHEMA.replace('envelope ASSET,', 'envelope BYTES, envelope_ckAsset ASSET,')
        self.assertEqual(validator.check(source), ['RolynSharedEntityV1.envelope: expected ASSET, found BYTES'])

    def test_other_fields_cannot_use_the_companion_exception(self):
        source = SWIFTDATA_SCHEMA.replace('CD_sharedID STRING,', 'CD_sharedID BYTES, CD_sharedID_ckAsset ASSET,')
        self.assertEqual(validator.check(source), ['CD_SharedMigrationRecord.CD_sharedID: expected STRING, found BYTES'])
        source = SWIFTDATA_SCHEMA.replace('schemaVersion INT64', 'schemaVersion STRING')
        self.assertEqual(validator.check(source), ['RolynSharedEntityV1.schemaVersion: expected INT64, found STRING'])

    def test_comments_do_not_provide_missing_asset_companions(self):
        for comment in ('// CD_backup_ckAsset ASSET', '/* CD_backup_ckAsset ASSET */'):
            with self.subTest(comment=comment):
                source = SWIFTDATA_SCHEMA.replace('CD_backup_ckAsset ASSET', comment)
                errors = validator.check(source)
                self.assertEqual(len(errors), 1)
                self.assertIn('CD_backup_ckAsset missing', errors[0])

    def test_new_record_types_and_fields_are_required(self):
        source = SWIFTDATA_SCHEMA.replace('RECORD TYPE CD_GoalRecord', 'RECORD TYPE CD_OldGoalRecord')
        self.assertEqual(validator.check(source), ['Missing record type: CD_GoalRecord'])
        source = SWIFTDATA_SCHEMA.replace('CD_rolloverSince TIMESTAMP', 'CD_rolloverSince INT64')
        self.assertEqual(validator.check(source), ['CD_BudgetRecord.CD_rolloverSince: expected TIMESTAMP, found INT64'])

    def test_missing_record_types_are_rejected(self):
        source = SWIFTDATA_SCHEMA.replace('RECORD TYPE "cloudkit.share"', 'RECORD TYPE "unrelated.share"')
        self.assertEqual(validator.check(source), ['Missing record type: cloudkit.share'])

    def test_cli_reports_success_and_rejects_invalid_schema(self):
        with tempfile.TemporaryDirectory(prefix='rolyn-cloudkit-schema-') as directory:
            source = Path(directory) / 'production.ckdb'
            source.write_text(SWIFTDATA_SCHEMA)
            result = subprocess.run([sys.executable, str(VALIDATOR), str(source)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('fields are present', result.stdout)
            source.write_text(SWIFTDATA_SCHEMA.replace('envelope ASSET', 'envelope STRING'))
            result = subprocess.run([sys.executable, str(VALIDATOR), str(source)], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('Production schema is not ready', result.stderr)
            self.assertIn('RolynSharedEntityV1.envelope', result.stderr)


if __name__ == '__main__':
    unittest.main()
