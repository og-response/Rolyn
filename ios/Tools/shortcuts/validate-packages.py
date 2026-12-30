#!/usr/bin/env python3
"""Validate the bundled shortcut packages without accessing iCloud or signing."""
import importlib.util
import os
import plistlib
import sys
from pathlib import Path
from shortcut_package import read_manifest, validate_package


def load_builder(name):
    path = Path(__file__).with_name(name)
    spec = importlib.util.spec_from_file_location(path.stem.replace('-', '_'), path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def main():
    manifest = read_manifest()
    for name in ('build-shortcut.py', 'build-wallet-shortcut.py', 'build-bank-shortcut.py'):
        builder = load_builder(name)
        builder.validate(plistlib.loads(builder.SOURCE.read_bytes()))
        validate_package(builder.SOURCE, builder.OUTPUT, manifest, os.environ.get('DEVELOPMENT_TEAM'))
        print(f'PASS: {builder.OUTPUT.name} is signed and matches the current source and Rolyn app')


if __name__ == '__main__':
    try:
        main()
    except (ValueError, KeyError, IndexError, StopIteration, OSError) as error:
        sys.exit(f'error: {error}. Rebuild the shortcut with its Tools/shortcuts/build-*.py script.')
