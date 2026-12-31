#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EXPECTED="$(tr -d '[:space:]' < "$ROOT/.xcodegen-version")"

XCODEGEN_BIN="$ROOT/build/tools/xcodegen/bin/xcodegen"
if [ ! -x "$XCODEGEN_BIN" ]; then
    XCODEGEN_BIN="$(command -v xcodegen || true)"
fi
[ -n "$XCODEGEN_BIN" ] || {
    printf 'xcodegen %s is required; install that exact version before generating.\n' "$EXPECTED" >&2
    exit 1
}

ACTUAL="$("$XCODEGEN_BIN" --version | awk '{print $NF}')"
if [ "$ACTUAL" != "$EXPECTED" ]; then
    printf 'xcodegen version mismatch: expected %s, found %s.\n' "$EXPECTED" "$ACTUAL" >&2
    exit 1
fi

if [ "${1:-}" = "--check" ]; then
    exit 0
fi

APP_BUNDLE_ID_VALUE="${APP_BUNDLE_ID:-}"
DEVELOPMENT_TEAM_VALUE="${DEVELOPMENT_TEAM:-}"
LOGO_SERVER_ANON_KEY_VALUE="${LOGO_SERVER_ANON_KEY:-}"
LOGO_SERVER_HOST_VALUE="${LOGO_SERVER_HOST:-}"
if [ -f "$ROOT/.env.local" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in
            APP_BUNDLE_ID=*)
                [ -n "$APP_BUNDLE_ID_VALUE" ] || APP_BUNDLE_ID_VALUE="${line#APP_BUNDLE_ID=}"
                ;;
            DEVELOPMENT_TEAM=*)
                [ -n "$DEVELOPMENT_TEAM_VALUE" ] || DEVELOPMENT_TEAM_VALUE="${line#DEVELOPMENT_TEAM=}"
                ;;
            LOGO_SERVER_ANON_KEY=*)
                [ -n "$LOGO_SERVER_ANON_KEY_VALUE" ] || LOGO_SERVER_ANON_KEY_VALUE="${line#LOGO_SERVER_ANON_KEY=}"
                ;;
            LOGO_SERVER_HOST=*)
                [ -n "$LOGO_SERVER_HOST_VALUE" ] || LOGO_SERVER_HOST_VALUE="${line#LOGO_SERVER_HOST=}"
                ;;
        esac
    done < "$ROOT/.env.local"
fi

export APP_BUNDLE_ID="${APP_BUNDLE_ID_VALUE:-com.ostinos.rolyn.app}"
if [[ ! "$APP_BUNDLE_ID" =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ ]]; then
    printf 'APP_BUNDLE_ID must look like com.example.rolyn.\n' >&2
    exit 1
fi

if [ -n "$DEVELOPMENT_TEAM_VALUE" ] && [[ ! "$DEVELOPMENT_TEAM_VALUE" =~ ^[A-Z0-9]{10}$ ]]; then
    printf 'DEVELOPMENT_TEAM must be a 10-character Apple Team ID.\n' >&2
    exit 1
fi

if [ -n "$DEVELOPMENT_TEAM_VALUE" ]; then
    export DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM_VALUE"
else
    unset DEVELOPMENT_TEAM
fi

if [ -n "$LOGO_SERVER_ANON_KEY_VALUE" ] && [[ ! "$LOGO_SERVER_ANON_KEY_VALUE" =~ ^[A-Za-z0-9._-]+$ ]]; then
    printf 'LOGO_SERVER_ANON_KEY contains unsupported characters.\n' >&2
    exit 1
fi

if [ -n "$LOGO_SERVER_ANON_KEY_VALUE" ]; then
    export LOGO_SERVER_ANON_KEY="$LOGO_SERVER_ANON_KEY_VALUE"
else
    unset LOGO_SERVER_ANON_KEY
fi

if [ -n "$LOGO_SERVER_HOST_VALUE" ] && [[ ! "$LOGO_SERVER_HOST_VALUE" =~ ^[A-Za-z0-9.-]+$ ]]; then
    printf 'LOGO_SERVER_HOST must be a bare hostname (no scheme or path).\n' >&2
    exit 1
fi

if [ -n "$LOGO_SERVER_HOST_VALUE" ]; then
    export LOGO_SERVER_HOST="$LOGO_SERVER_HOST_VALUE"
else
    unset LOGO_SERVER_HOST
fi

cd "$ROOT"
exec "$XCODEGEN_BIN" generate "$@"
