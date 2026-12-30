#!/usr/bin/env python3
"""Reject a production schema missing fields the app writes."""
import re
import sys
from pathlib import Path

REQUIRED = {
    "RolynSharedEntityV1": {"envelope": "ASSET", "schemaVersion": "INT64"},
    "CD_SharedMigrationRecord": {
        "CD_id": "STRING", "CD_sharedID": "STRING", "CD_zoneName": "STRING",
        "CD_ownerName": "STRING", "CD_timeZone": "STRING", "CD_ready": "INT64", "CD_backup": "ASSET",
    },
    "CD_SubscriptionRecord": {
        "CD_id": "STRING", "CD_workspaceId": "STRING", "CD_name": "STRING",
        "CD_amountMinor": "INT64", "CD_currencyCode": "STRING", "CD_currencyExponent": "INT64",
        "CD_cadence": "STRING", "CD_nextChargeDate": "TIMESTAMP", "CD_colorHex": "INT64", "CD_imageData": "ASSET",
    },
    "CD_CategoryRecord": {
        "CD_groupId": "STRING", "CD_groupName": "STRING", "CD_groupIcon": "STRING", "CD_groupColorHex": "INT64",
    },
    "CD_TransactionRecord": {
        "CD_receivedMinor": "INT64", "CD_receivedCurrencyCode": "STRING", "CD_receivedCurrencyExponent": "INT64",
    },
    "CD_BudgetRecord": {"CD_rolloverSince": "TIMESTAMP", "CD_rolloverBaseMinor": "INT64"},
    "CD_GoalRecord": {
        "CD_id": "STRING", "CD_workspaceId": "STRING", "CD_name": "STRING", "CD_icon": "STRING",
        "CD_colorHex": "INT64", "CD_targetMinor": "INT64", "CD_currencyCode": "STRING", "CD_currencyExponent": "INT64",
        "CD_deadline": "TIMESTAMP", "CD_monthlyMinor": "INT64", "CD_reminderDay": "INT64", "CD_createdAt": "TIMESTAMP",
    },
    "CD_GoalEntryRecord": {
        "CD_id": "STRING", "CD_goalId": "STRING", "CD_workspaceId": "STRING",
        "CD_amountMinor": "INT64", "CD_date": "TIMESTAMP",
    },
    "CD_QuickTemplateRecord": {
        "CD_id": "STRING", "CD_workspaceId": "STRING", "CD_name": "STRING", "CD_amountMinor": "INT64",
        "CD_currencyCode": "STRING", "CD_currencyExponent": "INT64", "CD_accountId": "STRING",
        "CD_categoryId": "STRING", "CD_subcategoryId": "STRING", "CD_createdAt": "TIMESTAMP",
    },
    "cloudkit.share": {"timeZone": "STRING"},
}

ASSET_COMPANIONS = {
    ("CD_SharedMigrationRecord", "CD_backup"): "CD_backup_ckAsset",
    ("CD_SubscriptionRecord", "CD_imageData"): "CD_imageData_ckAsset",
}


def check(source):
    source = re.sub(r"/\*.*?\*/|//[^\n]*", "", source, flags=re.S)
    records = dict(re.findall(r'RECORD\s+TYPE\s+"?([\w.]+)"?\s*\((.*?)\)\s*;', source, flags=re.S))
    errors = []
    for name, required in REQUIRED.items():
        if name not in records:
            errors.append(f"Missing record type: {name}")
            continue
        fields = dict(re.findall(r'(?:^|,)\s*"?([\w.]+)"?\s+([A-Z][A-Z0-9_]*)\b', records[name]))
        for field, kind in required.items():
            found = fields.get(field, "missing")
            if found == kind:
                continue
            companion = ASSET_COMPANIONS.get((name, field))
            if companion and found == "BYTES" and fields.get(companion) == "ASSET":
                continue
            if companion:
                actual = f"{found}, {companion} {fields.get(companion, 'missing')}"
                errors.append(f"{name}.{field}: expected ASSET or BYTES with {companion} ASSET, found {actual}")
            else:
                errors.append(f"{name}.{field}: expected {kind}, found {found}")
    return errors


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage: verify-cloudkit-schema.py production.ckdb")
    errors = check(Path(sys.argv[1]).read_text())
    if errors:
        sys.exit("Production schema is not ready:\n" + "\n".join(errors))
    print("Required record types and fields are present.")
