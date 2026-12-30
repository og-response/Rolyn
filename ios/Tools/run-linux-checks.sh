#!/usr/bin/env bash
# Checks that run on Linux. Xcode tests run on a Mac.
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root"

python3 ios/Tools/test_verify_cloudkit_schema.py
python3 -m unittest discover -s ios/Tools/shortcuts -p 'test_*.py'
python3 ios/Tools/shortcuts/validate-packages.py
python3 -m unittest discover -s ios/Tools -p 'test_verify_intent_descriptions.py'
python3 ios/Tools/verify-intent-descriptions.py ios/Rolyn
python3 ios/Tools/build_emoji_keywords.py --verify-existing
python3 -m unittest discover -s ios/Tools -p 'test_check_unique_keys.py'
python3 ios/Tools/check_unique_keys.py
