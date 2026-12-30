#!/usr/bin/env python3
"""Validate and sign the Wallet notification automation that Rolyn offers on iOS 27."""
import argparse
import plistlib
from pathlib import Path
import subprocess
import sys
import tempfile
from shortcut_package import BUNDLE_ID, require, save_package, team_id_from_env, validate_descriptor

ROOT = Path(__file__).resolve().parents[2]
SOURCE = Path(__file__).with_name('Rolyn-Wallet.plist')
OUTPUT = ROOT / 'Rolyn/Resources/Shortcuts/Rolyn Wallet.shortcut'
WALLET = {'BundleIdentifier': 'com.apple.Passbook', 'Name': 'Wallet', 'TeamIdentifier': '0000000000'}
FIELDS = {'amount': 'Body', 'merchant': 'Subtitle', 'card': 'Title'}


def validate(workflow):
    triggers = workflow.get('WFWorkflowTriggers') or []
    require(len(triggers) == 1 and triggers[0]['WFTriggerIdentifier'] == 'WFNotificationTrigger',
            'Exactly one notification trigger is required')
    require(triggers[0]['WFTriggerSerializedParameters']['SelectedApps'] == WALLET, 'Trigger must watch Wallet')
    actions = workflow['WFWorkflowActions']
    require([a['WFWorkflowActionIdentifier'] for a in actions] == [f'{BUNDLE_ID}.LogWalletNotificationIntent'],
            'Exactly one Rolyn Wallet action is required')
    validate_descriptor(actions[0], 'LogWalletNotificationIntent')
    parameters = actions[0]['WFWorkflowActionParameters']
    for name, notification_field in FIELDS.items():
        attachment = parameters[name]['Value']['attachmentsByRange']['{0, 1}']
        require(attachment['Type'] == 'TriggerOutput', f'{name} must come from the notification trigger')
        require(attachment.get('TriggerIdentifier') == 'WFNotificationTrigger', f'{name} must use the notification trigger')
        require(attachment['Aggrandizements'][0]['PropertyName'] == notification_field,
                f'{name} must extract notification {notification_field}')
    require(not workflow.get('WFWorkflowImportQuestions'), 'Notification values must not ask import questions')
    require('passUniqueID' not in repr(workflow), 'Never ship someone else’s Wallet card IDs')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--validate-only', action='store_true', help='Validate without signing or accessing iCloud')
    parser.add_argument('--team-id', help='App signing team; defaults to DEVELOPMENT_TEAM in ios/.env.local')
    args = parser.parse_args()
    workflow = plistlib.loads(SOURCE.read_bytes())
    validate(workflow)
    if args.validate_only:
        print('PASS: Wallet automation watches Wallet notifications and supplies notification fields to Rolyn')
        return
    descriptor = workflow['WFWorkflowActions'][0]['WFWorkflowActionParameters']['AppIntentDescriptor']
    team = args.team_id or team_id_from_env()
    descriptor['TeamIdentifier'] = team
    validate_descriptor(workflow['WFWorkflowActions'][0], 'LogWalletNotificationIntent', allow_placeholder=False)
    validate(workflow)
    with tempfile.TemporaryDirectory(prefix='rolyn-wallet-') as tmp:
        unsigned = Path(tmp) / 'unsigned.shortcut'
        signed = Path(tmp) / 'Rolyn Wallet.shortcut'
        unsigned.write_bytes(plistlib.dumps(workflow, fmt=plistlib.FMT_BINARY))
        result = subprocess.run(
            ['shortcuts', 'sign', '--mode', 'anyone', '--input', str(unsigned), '--output', str(signed)],
            capture_output=True, text=True
        )
        if result.returncode or not signed.exists() or not signed.read_bytes().startswith(b'AEA1'):
            sys.exit(result.stderr.strip() or result.stdout.strip() or 'shortcuts sign returned no signed file')
        save_package(SOURCE, OUTPUT, signed.read_bytes(), team)
    print(f'Signed shortcut: {OUTPUT}')


if __name__ == '__main__':
    main()
