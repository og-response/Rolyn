#!/usr/bin/env python3
"""Validate and sign Rolyn's card payment shortcut with Apple's macOS CLI."""
import argparse
import plistlib
from pathlib import Path
import subprocess
import sys
import tempfile
from shortcut_package import BUNDLE_ID, require, save_package, team_id_from_env, validate_descriptor

ROOT = Path(__file__).resolve().parents[2]
SOURCE = Path(__file__).with_name('Rolyn-Apple-Pay.plist')
OUTPUT = ROOT / 'Rolyn/Resources/Shortcuts/Rolyn Apple Pay.shortcut'


def validate(workflow):
    actions = workflow['WFWorkflowActions']
    intents = [a for a in actions if a['WFWorkflowActionIdentifier'] == f'{BUNDLE_ID}.LogExpenseIntent']
    require(len(intents) == 1, 'Exactly one purchase action is required')
    validate_descriptor(intents[0], 'LogExpenseIntent')
    parameters = intents[0]['WFWorkflowActionParameters']
    for field in ('amount', 'currency', 'merchant', 'card'):
        value = parameters[field]
        require(isinstance(value, dict), f'{field} must be a variable, never a sample payment')
    def token(value):
        body = value['Value']
        return body.get('attachmentsByRange', {}).get('{0, 1}', body)

    def property_name(value):
        return [a.get('PropertyName') for a in token(value).get('Aggrandizements', []) if a['Type'] == 'WFPropertyVariableAggrandizement']

    extraction = next(a for a in actions if a['WFWorkflowActionIdentifier'] == 'is.workflow.actions.setvariable')
    require(property_name(extraction['WFWorkflowActionParameters']['WFInput']) == ['Amount'], 'Extract Wallet Amount')
    require(token(parameters['amount'])['VariableName'] == 'Wallet amount', 'Amount must use Wallet amount')
    require(property_name(parameters['amount']) == ['Currency Amount'], 'Amount must extract Currency Amount')
    require(token(parameters['currency'])['VariableName'] == 'Wallet amount', 'Currency must use Wallet amount')
    require(property_name(parameters['currency']) == ['Currency Code'], 'Currency must extract Currency Code')
    require(property_name(parameters['merchant']) == ['Merchant'], 'Merchant must come from the payment')
    require(property_name(parameters['card']) == ['Card or Pass'], 'Card must come from the payment')
    conditional = actions[0]['WFWorkflowActionParameters']
    require(actions[0]['WFWorkflowActionIdentifier'] == 'is.workflow.actions.conditional', 'Manual run needs a setup branch')
    require(conditional['WFCondition'] == 101, 'Manual empty run must take the setup branch')
    require(actions[1]['WFWorkflowActionIdentifier'] == 'is.workflow.actions.alert', 'Manual run needs setup instructions')
    require(actions[2]['WFWorkflowActionParameters']['WFControlFlowMode'] == 1, 'Missing setup Else branch')
    require(actions[-1]['WFWorkflowActionParameters']['WFControlFlowMode'] == 2, 'Missing setup End branch')
    require(not workflow.get('WFWorkflowTriggers'), 'Wallet cards must be selected on the importing device')
    require(not workflow.get('WFWorkflowImportQuestions'), 'Payment values should not require import questions')
    allowed = {f'{BUNDLE_ID}.LogExpenseIntent', 'is.workflow.actions.conditional',
               'is.workflow.actions.alert', 'is.workflow.actions.exit', 'is.workflow.actions.setvariable'}
    require(all(a['WFWorkflowActionIdentifier'] in allowed for a in actions), 'Unexpected action in template')
    require('passUniqueID' not in repr(workflow), 'Never ship someone else’s Wallet card IDs')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--validate-only', action='store_true')
    parser.add_argument('--team-id', help='App signing team; must match Rolyn’s DEVELOPMENT_TEAM')
    args = parser.parse_args()
    workflow = plistlib.loads(SOURCE.read_bytes())
    validate(workflow)
    if args.validate_only:
        print('PASS: card payment shortcut has the correct Rolyn app and prefilled payment variables')
        return
    team = args.team_id or team_id_from_env()
    require(len(team) == 10 and team.isalnum() and team.isupper(), 'Invalid --team-id')
    if team:
        for action in workflow['WFWorkflowActions']:
            descriptor = action['WFWorkflowActionParameters'].get('AppIntentDescriptor')
            if descriptor:
                descriptor['TeamIdentifier'] = team
                validate_descriptor(action, 'LogExpenseIntent', allow_placeholder=False)
    validate(workflow)
    with tempfile.TemporaryDirectory(prefix='rolyn-shortcut-') as tmp:
        unsigned = Path(tmp) / 'Rolyn Apple Pay.unsigned.shortcut'
        signed = Path(tmp) / 'Rolyn Apple Pay.shortcut'
        unsigned.write_bytes(plistlib.dumps(workflow, fmt=plistlib.FMT_BINARY))
        result = subprocess.run(
            ['shortcuts', 'sign', '--mode', 'anyone', '--input', str(unsigned), '--output', str(signed)],
            capture_output=True, text=True
        )
        if result.returncode:
            print(result.stderr.strip() or result.stdout.strip(), file=sys.stderr)
            if 'signed into iCloud' in result.stderr + result.stdout:
                print(
                    'This message can also mean iCloud access for Shortcuts is disabled. '
                    'Check System Settings → Apple Account → iCloud → See All → Shortcuts, '
                    'even if Shortcuts → Settings → iCloud Sync is already on. '
                    'Do not sign out of your Apple Account just because of this error.',
                    file=sys.stderr
                )
            raise SystemExit(result.returncode)
        data = signed.read_bytes()
        if not data.startswith(b'AEA1'):
            raise RuntimeError('Apple did not return a signed AEA shortcut; existing resource was left untouched')
        save_package(SOURCE, OUTPUT, data, team)
    print(f'Signed shortcut: {OUTPUT}')
    print('Regenerate the Xcode project with xcodegen generate --spec ios/project.yml before building.')

if __name__ == '__main__':
    main()
