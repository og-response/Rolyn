#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODE="${1:-archive}"
RELEASE_DIR="${ROLYN_RELEASE_DIR:-$ROOT/build/TestFlight}"
BUILD_NUMBER="${ROLYN_BUILD_NUMBER:-$(date +%y%m.%d).1}"
case "$MODE" in archive|upload) ;; *) echo 'Usage: release-testflight.sh [archive|upload]' >&2; exit 2 ;; esac
[[ "$BUILD_NUMBER" =~ ^[1-9][0-9]{0,3}(\.[0-9]{1,2}){0,2}$ ]] || {
    echo 'ROLYN_BUILD_NUMBER must have up to three numeric components (4.2.2 digits).' >&2; exit 2;
}
python3 "$ROOT/Tools/verify-intent-descriptions.py" "$ROOT/Rolyn"
if [ "${ROLYN_WITHOUT_LOGOS:-0}" != 1 ] && ! ls "$ROOT/Rolyn/Resources/BrandLogos/"BrandLogo-*.png >/dev/null 2>&1; then
    echo 'No brand logos in Rolyn/Resources/BrandLogos. Add them, or set ROLYN_WITHOUT_LOGOS=1 to release with category icons.' >&2
    exit 2
fi
mkdir -p "$RELEASE_DIR"
"$ROOT/Tools/generate-project.sh"

AUTH_ARGS=(-allowProvisioningUpdates)
if [ -n "${APP_STORE_CONNECT_KEY_PATH:-}" ]; then
    : "${APP_STORE_CONNECT_KEY_ID:?Set APP_STORE_CONNECT_KEY_ID}"
    : "${APP_STORE_CONNECT_ISSUER_ID:?Set APP_STORE_CONNECT_ISSUER_ID}"
    AUTH_ARGS+=(-authenticationKeyPath "$APP_STORE_CONNECT_KEY_PATH" -authenticationKeyID "$APP_STORE_CONNECT_KEY_ID" -authenticationKeyIssuerID "$APP_STORE_CONNECT_ISSUER_ID")
fi
if ! xcodebuild archive -project "$ROOT/Rolyn.xcodeproj" -scheme Rolyn \
    -configuration Release -destination 'generic/platform=iOS' \
    -archivePath "$RELEASE_DIR/Rolyn.xcarchive" -derivedDataPath "$RELEASE_DIR/DerivedData" \
    "${AUTH_ARGS[@]}" \
    CURRENT_PROJECT_VERSION="$BUILD_NUMBER" INFOPLIST_KEY_CFBundleVersion="$BUILD_NUMBER" \
    > "$RELEASE_DIR/archive.log" 2>&1; then
    rg 'error:|ARCHIVE FAILED' "$RELEASE_DIR/archive.log" || true
    printf 'Archive failed. Full log: %s\n' "$RELEASE_DIR/archive.log" >&2
    exit 1
fi
printf 'Signed archive: %s\n' "$RELEASE_DIR/Rolyn.xcarchive"
[ "$MODE" = upload ] || exit 0

: "${ROLYN_PRODUCTION_SCHEMA:?Set ROLYN_PRODUCTION_SCHEMA to a freshly exported production .ckdb file}"
python3 "$ROOT/Tools/verify-cloudkit-schema.py" "$ROLYN_PRODUCTION_SCHEMA"
if ! xcodebuild -exportArchive -archivePath "$RELEASE_DIR/Rolyn.xcarchive" \
    -exportOptionsPlist "$ROOT/Tools/Release/ExportOptions.plist" \
    -exportPath "$RELEASE_DIR/Upload" "${AUTH_ARGS[@]}" \
    > "$RELEASE_DIR/upload.log" 2>&1; then
    rg 'error:|Error|EXPORT FAILED' "$RELEASE_DIR/upload.log" || true
    printf 'Upload failed. Full log: %s\n' "$RELEASE_DIR/upload.log" >&2
    exit 1
fi
printf 'Upload accepted by Apple. Wait for App Store Connect processing before inviting testers.\n'
