#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="$(tr -d '[:space:]' < "$ROOT/.xcodegen-version")"
# GitHub release asset digest, checked before extraction/execution.
case "$VERSION" in
  2.45.4) DIGEST=090ec29491aad50aec10631bf6e62253fed733c50f3aab0f5ffc86bc170bdbef ;;
  *) printf 'Review and add the release checksum for XcodeGen %s.\n' "$VERSION" >&2; exit 1 ;;
esac
DEST="$ROOT/build/tools"
mkdir -p "$DEST"
ARCHIVE="$DEST/xcodegen-$VERSION.zip"
curl --fail --location --silent --show-error --proto '=https' --tlsv1.2 \
  "https://github.com/yonaskolb/XcodeGen/releases/download/$VERSION/xcodegen.zip" -o "$ARCHIVE"
printf '%s  %s\n' "$DIGEST" "$ARCHIVE" | shasum -a 256 -c -
unzip -oq "$ARCHIVE" -d "$DEST"
"$DEST/xcodegen/bin/xcodegen" --version
