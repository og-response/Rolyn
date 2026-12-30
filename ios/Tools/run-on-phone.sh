#!/usr/bin/env bash
# Build the current Rolyn sources and put them on the connected iPhone.
#
#   Tools/run-on-phone.sh
#   Tools/run-on-phone.sh --no-launch
#   Rolyn_PHONE_ID=<coredevice-uuid> Tools/run-on-phone.sh
#   Rolyn_CONFIGURATION=Debug Tools/run-on-phone.sh
#   Rolyn_WITH_WIDGET=1 Tools/run-on-phone.sh
#
# Always compiles from the tree as it is now: the project is generated first, so
# added and removed files count. Release by default — that is the build that has
# been shipping to this device. DerivedData is isolated under build/phone so a
# simulator run in another window cannot steal the product.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT_GENERATOR="$ROOT/Tools/generate-project.sh"
SCHEME="Rolyn"
ENV_BUNDLE_ID="$(sed -n 's/^APP_BUNDLE_ID=//p' "$ROOT/.env.local" 2>/dev/null | head -1)"
BUNDLE_ID="${APP_BUNDLE_ID:-${ENV_BUNDLE_ID:-com.ostinos.rolyn.app}}"
CONFIGURATION="${Rolyn_CONFIGURATION:-Release}"
DERIVED="$ROOT/build/phone"
LOG="${TMPDIR:-/tmp}/Rolyn-phone.log"
LAUNCH=1

say() { printf '\n\033[1m▸ %s\033[0m\n' "$*"; }
fail() { printf '\033[31m✗ %s\033[0m\n' "$*" >&2; exit 1; }

usage() {
    sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
    exit 2
}

while [ $# -gt 0 ]; do
    case "$1" in
        --no-launch) LAUNCH=0; shift ;;
        -h|--help) usage ;;
        *) fail "unknown option: $1" ;;
    esac
done

cd "$ROOT"

WIDGET_STRIPPED=0
PROJECT_YML_BACKUP=""

can_sign_widget() {
    python3 - "$BUNDLE_ID.widget" <<'PY'
import pathlib, plistlib, subprocess, sys

needle = sys.argv[1]
roots = [
    pathlib.Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles",
    pathlib.Path.home() / "Library/MobileDevice/Provisioning Profiles",
]
for root in roots:
    if not root.is_dir():
        continue
    for path in root.glob("*.mobileprovision"):
        try:
            plist = plistlib.loads(subprocess.check_output(["security", "cms", "-D", "-i", str(path)]))
        except Exception:
            continue
        app_id = str((plist.get("Entitlements") or {}).get("application-identifier") or "")
        if app_id.endswith(needle):
            sys.exit(0)

# Automatic signing can create the widget App ID only when Xcode has an Apple ID.
plist = pathlib.Path.home() / "Library/Preferences/com.apple.dt.Xcode.plist"
try:
    raw = subprocess.check_output(
        ["plutil", "-extract", "DVTDeveloperAccountManagerAppleIDLists.IDE.Identifiers.Prod", "json", "-o", "-", str(plist)],
        stderr=subprocess.DEVNULL,
        text=True,
    )
except Exception:
    sys.exit(1)
raw = raw.strip()
if raw and raw not in {"[]", ""}:
    sys.exit(0)
sys.exit(1)
PY
}

# Automatic signing cannot create a profile for a new widget App ID when no
# account is available. Device builds can omit the widget until its profile
# exists; simulator builds keep the widget.
omit_widget_for_device_if_unsigned() {
    [ "${Rolyn_WITH_WIDGET:-0}" = "1" ] && return 0
    can_sign_widget && return 0
    command -v xcodegen >/dev/null 2>&1 || fail "xcodegen is required to build without the unsigned widget"
    grep -q "target: RolynWidget" "$ROOT/project.yml" || return 0
    say "no profile for $BUNDLE_ID.widget — embedding skipped for this device build"
    printf '  Add an Apple ID in Xcode → Settings → Accounts, then rerun to install the widget.\n'
    PROJECT_YML_BACKUP="$(mktemp -t Rolyn-project-yml)"
    cp "$ROOT/project.yml" "$PROJECT_YML_BACKUP"
    python3 - "$ROOT/project.yml" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
needle = "      - target: RolynWidget\n        embed: true\n"
text = path.read_text()
if needle not in text:
    sys.exit("project.yml is missing the RolynWidget embed dependency")
path.write_text(text.replace(needle, "", 1))
PY
    WIDGET_STRIPPED=1
    "$PROJECT_GENERATOR"
}

restore_project_yml() {
    [ "$WIDGET_STRIPPED" = 1 ] || return 0
    [ -n "$PROJECT_YML_BACKUP" ] && [ -f "$PROJECT_YML_BACKUP" ] || return 0
    cp "$PROJECT_YML_BACKUP" "$ROOT/project.yml"
    rm -f "$PROJECT_YML_BACKUP"
    WIDGET_STRIPPED=0
    command -v xcodegen >/dev/null 2>&1 && "$PROJECT_GENERATOR" >/dev/null
}

generate_project() {
    export PATH="$ROOT/build/tools/xcodegen/bin:$PATH"
    if ! "$PROJECT_GENERATOR" --check 2>/dev/null; then
        say "installing the pinned xcodegen"
        "$ROOT/Tools/install-xcodegen.sh"
    fi
    say "xcodegen generate"
    "$PROJECT_GENERATOR"
    grep -qE 'DEVELOPMENT_TEAM = "?[A-Z0-9]{10}"?;' "$ROOT/Rolyn.xcodeproj/project.pbxproj" \
        || fail "no Apple Team ID — add DEVELOPMENT_TEAM=<your 10-character Team ID> to ios/.env.local"
}

# Two xcodebuild runs against the same DerivedData corrupt each other. This
# script uses its own folder, but a second phone-build still collides with it.
require_exclusive_build() {
    if pgrep -f 'Developer/usr/bin/xcodebuild' >/dev/null 2>&1; then
        pgrep -fl 'Developer/usr/bin/xcodebuild' | head -3
        fail "another xcodebuild is running — wait for it or kill it"
    fi
}

# Prints: <coredevice-id>\t<name>
pick_phone() {
    if [ -n "${Rolyn_PHONE_ID:-}" ]; then
        printf '%s\t%s\n' "$Rolyn_PHONE_ID" "${Rolyn_PHONE_NAME:-iPhone}"
        return
    fi

    command -v python3 >/dev/null 2>&1 || fail "python3 is required to read devicectl JSON"
    local json
    json="$(mktemp -t Rolyn-devices)"
    xcrun devicectl list devices --json-output "$json" >/dev/null
    python3 - "$json" <<'PY'
import json, sys

path = sys.argv[1]
with open(path) as fh:
    payload = json.load(fh)

devices = payload.get("result", {}).get("devices") or payload.get("devices") or []
picked = []
for device in devices:
    hardware = device.get("hardwareProperties") or {}
    props = device.get("deviceProperties") or {}
    conn = device.get("connectionProperties") or {}
    if hardware.get("reality") != "physical":
        continue
    if hardware.get("deviceType") != "iPhone":
        continue
    ident = device.get("identifier") or hardware.get("udid")
    name = props.get("name") or hardware.get("marketingName") or ident
    if not ident:
        continue
    transport = str(conn.get("transportType") or "").lower()
    tunnel = str(conn.get("tunnelState") or "").lower()
    boot = str(props.get("bootState") or "").lower()
    # Prefer a live tunnel, then USB, then a booted phone on the LAN.
    score = 0
    if tunnel == "connected":
        score += 8
    if "wired" in transport or transport == "usb":
        score += 4
    if "localnetwork" in transport:
        score += 2
    if boot == "booted":
        score += 1
    picked.append((-score, name, ident))

if not picked:
    sys.exit(1)
picked.sort()
_, name, ident = picked[0]
sys.stdout.write(f"{ident}\t{name}\n")
PY
    local status=$?
    rm -f "$json"
    [ "$status" -eq 0 ] || fail "no iPhone found — plug it in, unlock it, trust this Mac"
}

app_path() {
    local dest="$1"
    xcodebuild \
        -project "$ROOT/Rolyn.xcodeproj" \
        -scheme "$SCHEME" \
        -configuration "$CONFIGURATION" \
        -destination "$dest" \
        -derivedDataPath "$DERIVED" \
        -showBuildSettings \
        2>/dev/null \
    | awk -F' = ' '/Build settings for action build and target /{app=($0 ~ /target Rolyn:/)} app && / BUILT_PRODUCTS_DIR/{d=$2} app && / FULL_PRODUCT_NAME/{n=$2} END{print d"/"n}'
}

trap restore_project_yml EXIT
require_exclusive_build
generate_project
omit_widget_for_device_if_unsigned

PHONE_LINE="$(pick_phone)"
PHONE_ID="${PHONE_LINE%%	*}"
PHONE_NAME="${PHONE_LINE#*	}"
DEST="platform=iOS,id=$PHONE_ID"

say "phone: $PHONE_NAME ($PHONE_ID)"
say "build $CONFIGURATION for device"

mkdir -p "$DERIVED"
if xcodebuild \
    -project "$ROOT/Rolyn.xcodeproj" \
    -scheme "$SCHEME" \
    -configuration "$CONFIGURATION" \
    -destination "$DEST" \
    -derivedDataPath "$DERIVED" \
    -allowProvisioningUpdates \
    -allowProvisioningDeviceRegistration \
    build >"$LOG" 2>&1
then
    grep -m1 'BUILD SUCCEEDED' "$LOG" || true
else
    grep -E 'error:|BUILD FAILED' "$LOG" | head -30
    fail "build failed — full log: $LOG"
fi

APP="$(app_path "$DEST")"
[ -d "$APP" ] || fail "no built app at $APP"

say "install $APP"
if ! xcrun devicectl device install app --device "$PHONE_ID" "$APP" >"$LOG.install" 2>&1; then
    cat "$LOG.install"
    fail "install failed — unlock the phone, keep it awake, Developer Mode on"
fi
grep -E 'App installed|installed' "$LOG.install" | tail -3 || true

if [ "$LAUNCH" -eq 1 ]; then
    say "launch $BUNDLE_ID"
    xcrun devicectl device process launch --terminate-existing --device "$PHONE_ID" "$BUNDLE_ID" >/dev/null
fi

say "done — $CONFIGURATION on $PHONE_NAME"
