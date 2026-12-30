"""Shared validation and provenance for bundled signed shortcut files."""
import hashlib
import json
import os
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BUNDLE_ID = 'com.ostinos.rolyn.app'
MANIFEST = Path(__file__).with_name('package-manifest.json')


def require(condition, message):
    if not condition:
        raise ValueError(message)


def validate_descriptor(action, intent, allow_placeholder=True):
    require(action.get('WFWorkflowActionIdentifier') == f'{BUNDLE_ID}.{intent}',
            f'{intent} must target the installed Rolyn app')
    descriptor = action['WFWorkflowActionParameters']['AppIntentDescriptor']
    require(descriptor.get('AppIntentIdentifier') == intent, f'Incorrect {intent} descriptor')
    require(descriptor.get('BundleIdentifier') == BUNDLE_ID, 'Incorrect Rolyn bundle identifier')
    require(descriptor.get('Name') == 'Rolyn', 'Incorrect application name')
    team = descriptor.get('TeamIdentifier', '')
    require(bool(re.fullmatch(r'[A-Z0-9]{10}', team)) or (allow_placeholder and team == 'TEAM_ID'),
            'A valid DEVELOPMENT_TEAM is required')
    return team


def team_id_from_env():
    team = os.environ.get('DEVELOPMENT_TEAM')
    if not team:
        env = ROOT / '.env.local'
        for line in env.read_text().splitlines() if env.exists() else []:
            if line.startswith('DEVELOPMENT_TEAM='):
                team = line.split('=', 1)[1].strip().strip('\"\'')
                break
    require(bool(team and re.fullmatch(r'[A-Z0-9]{10}', team)),
            'DEVELOPMENT_TEAM is missing or invalid; pass --team-id')
    return team


def validate_signed(data):
    require(len(data) > 12 and data.startswith(b'AEA1'), 'Shortcut must be a signed AEA distribution file')


def read_manifest():
    if not MANIFEST.exists():
        return {'version': 1, 'packages': {}}
    manifest = json.loads(MANIFEST.read_text())
    require(manifest.get('version') == 1 and isinstance(manifest.get('packages'), dict),
            'Invalid shortcut package manifest')
    return manifest


def save_package(source, output, data, team):
    validate_signed(data)
    manifest = read_manifest()
    manifest['packages'][output.name] = {
        'source_sha256': hashlib.sha256(source.read_bytes()).hexdigest(),
        'signed_sha256': hashlib.sha256(data).hexdigest(),
        'bundle_identifier': BUNDLE_ID,
        'team_identifier': team,
    }
    output.parent.mkdir(parents=True, exist_ok=True)
    temporary_output = output.with_suffix('.shortcut.tmp')
    temporary_output.write_bytes(data)
    temporary_output.replace(output)
    temporary_manifest = MANIFEST.with_suffix('.json.tmp')
    temporary_manifest.write_text(json.dumps(manifest, indent=2, sort_keys=True) + '\n')
    temporary_manifest.replace(MANIFEST)


def validate_package(source, output, manifest, expected_team=None):
    require(output.is_file(), f'Missing signed shortcut: {output.name}')
    data = output.read_bytes()
    validate_signed(data)
    record = manifest.get('packages', {}).get(output.name)
    require(isinstance(record, dict), f'Missing package provenance: {output.name}; rebuild the shortcut')
    require(record.get('source_sha256') == hashlib.sha256(source.read_bytes()).hexdigest(),
            f'Source changed without re-signing {output.name}')
    require(record.get('signed_sha256') == hashlib.sha256(data).hexdigest(),
            f'Signed package changed without rebuilding {output.name}')
    require(record.get('bundle_identifier') == BUNDLE_ID, f'Wrong app in {output.name}')
    require(bool(re.fullmatch(r'[A-Z0-9]{10}', record.get('team_identifier', ''))),
            f'Invalid signing team in {output.name}')
    if expected_team:
        require(record['team_identifier'] == expected_team, f'Wrong signing team in {output.name}')
