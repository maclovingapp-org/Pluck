#!/usr/bin/env bash
#
# Builds Pluck, stages it at dist/Pluck.app, signs it, installs it in /Applications and
# launches it from there.
#
#   ./script/build_and_run.sh              build (Release), stage, sign, install, launch
#   ./script/build_and_run.sh --verify     …and confirm the app process is running
#   ./script/build_and_run.sh --logs       …and stream Pluck's (redacted) log afterwards
#   ./script/build_and_run.sh --lab        also build Selection Lab into dist/SelectionLab.app
#   ./script/build_and_run.sh --debug      build the Debug configuration
#   ./script/build_and_run.sh --no-launch  build, stage, sign and install only
#   ./script/build_and_run.sh --no-install leave /Applications alone; launch dist/Pluck.app
#
# Every build gets the next build number automatically (counted in build/, untracked) and the marketing
# version from VERSION. Use script/release.sh to cut a numbered release.
#
# Signing uses PLUCK_SIGN_IDENTITY when set, otherwise the first Apple Development or
# Developer ID identity in the keychain that belongs to team PLUCK_TEAM_ID (default
# YOURTEAMID), otherwise an explicit ad-hoc signature.
#
# Pluck is installed at the same path (/Applications/Pluck.app) with the same bundle
# identifier and, with a development certificate, the same designated requirement, so
# macOS keeps Accessibility permission across builds. Ad-hoc signatures change with every
# build, though; see README.md › “Accessibility after rebuilding”.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="$ROOT/Pluck.xcodeproj"
BUNDLE_ID="com.macloving.pluck"
DERIVED_DATA="$ROOT/build/DerivedData"
LOG_DIR="$ROOT/build/logs"
DIST="$ROOT/dist"
APP="$DIST/Pluck.app"
INSTALLED_APP="/Applications/Pluck.app"

CONFIGURATION="Release"
VERIFY=0
STREAM_LOGS=0
LAUNCH=1
BUILD_LAB=0
INSTALL=1

usage() {
    sed -n '3,17p' "$0" | sed 's/^# \{0,1\}//'
}

for argument in "$@"; do
    case "$argument" in
        --verify) VERIFY=1 ;;
        --logs) STREAM_LOGS=1 ;;
        --lab) BUILD_LAB=1 ;;
        --debug) CONFIGURATION="Debug" ;;
        --no-launch) LAUNCH=0 ;;
        --no-install) INSTALL=0 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $argument" >&2; usage >&2; exit 64 ;;
    esac
done

step() { printf '\033[1m▸ %s\033[0m\n' "$1"; }
fail() { printf '\033[31m✗ %s\033[0m\n' "$1" >&2; exit 1; }

mkdir -p "$LOG_DIR" "$DIST"

# shellcheck source=version.sh
source "$ROOT/script/version.sh"
VERSION="${PLUCK_VERSION:-$(current_version)}" || fail "Invalid VERSION file"
# The numbers go to xcodebuild on its command line; tracked files are only changed by
# script/release.sh, so a development build leaves the git tree clean.
BUILD_NUMBER="${PLUCK_BUILD_NUMBER:-$(next_local_build_number)}"

# 1. Stop a running Pluck safely: ask it to quit, then escalate only if needed.
step "Stopping any running Pluck"
running_pids() { pgrep -f "/Pluck.app/Contents/MacOS/Pluck\$" || true; }
if [[ -n "$(running_pids)" ]]; then
    /usr/bin/osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
    for _ in {1..30}; do
        [[ -z "$(running_pids)" ]] && break
        sleep 0.2
    done
    if [[ -n "$(running_pids)" ]]; then
        running_pids | xargs kill -TERM 2>/dev/null || true
        sleep 1
    fi
    [[ -z "$(running_pids)" ]] || running_pids | xargs kill -KILL 2>/dev/null || true
fi

# 2. Build. Harper (grammar checking) is compiled from source first.
step "Building Harper"
"$ROOT/script/build_harper.sh" >"$LOG_DIR/harper-build.log" 2>&1 || { tail -20 "$LOG_DIR/harper-build.log" >&2; fail "Harper build failed. Full log: $LOG_DIR/harper-build.log"; }
build_scheme() {
    local scheme="$1" log="$LOG_DIR/$1-build.log"
    step "Building $scheme $VERSION ($BUILD_NUMBER, $CONFIGURATION)"
    if ! /usr/bin/xcodebuild \
        -project "$PROJECT" \
        -scheme "$scheme" \
        -configuration "$CONFIGURATION" \
        -derivedDataPath "$DERIVED_DATA" \
        -destination "platform=macOS" \
        MARKETING_VERSION="$VERSION" \
        CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
        build >"$log" 2>&1; then
        grep -E "error:|\*\* BUILD FAILED" "$log" | head -40 >&2 || tail -40 "$log" >&2
        fail "Build of $scheme failed. Full log: $log"
    fi
}
build_scheme Pluck
BUILT_APP="$DERIVED_DATA/Build/Products/$CONFIGURATION/Pluck.app"
[[ -d "$BUILT_APP" ]] || fail "Built app not found at $BUILT_APP"

# 3. Stage at the stable location. Replace atomically so a failed copy never leaves a
#    half-written bundle at dist/Pluck.app.
step "Staging dist/Pluck.app"
STAGING="$DIST/.Pluck.app.staging"
rm -rf "$STAGING"
/usr/bin/ditto "$BUILT_APP" "$STAGING" || fail "Could not copy the built app"
cp "$ROOT/README.md" "$STAGING/Contents/Resources/README.md" 2>/dev/null || true
STAGED_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$STAGING/Contents/Info.plist")"
[[ "$STAGED_ID" == "$BUNDLE_ID" ]] || fail "Unexpected bundle identifier: $STAGED_ID"
STAGED_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$STAGING/Contents/Info.plist")"
STAGED_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$STAGING/Contents/Info.plist")"
[[ "$STAGED_VERSION" == "$VERSION" && "$STAGED_BUILD" == "$BUILD_NUMBER" ]] \
    || fail "Version mismatch: built $STAGED_VERSION ($STAGED_BUILD), expected $VERSION ($BUILD_NUMBER)"

# 4. Sign.
IDENTITY="${PLUCK_SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
    TEAM_ID="${PLUCK_TEAM_ID:-}"
    while IFS= read -r CANDIDATE; do
        # The certificate's OU is its team; skip identities from other teams.
        SUBJECT="$(/usr/bin/security find-certificate -c "$CANDIDATE" -p 2>/dev/null \
            | /usr/bin/openssl x509 -noout -subject 2>/dev/null || true)"
        if [[ "$SUBJECT" =~ OU\ ?=\ ?$TEAM_ID ]]; then
            IDENTITY="$CANDIDATE"
            break
        fi
    done < <(/usr/bin/security find-identity -v -p codesigning 2>/dev/null \
        | grep -E '"(Apple Development|Developer ID Application):' \
        | sed -E 's/.*"(.*)".*/\1/' || true)
fi
if [[ -z "$IDENTITY" ]]; then
    IDENTITY="-"
    step "Signing ad hoc (no development identity found)"
else
    step "Signing with “${IDENTITY}”"
fi
: >"$LOG_DIR/codesign.log"
# Nested code first: the grammar helper, then the app that seals it.
for SERVICE in "$STAGING"/Contents/XPCServices/*.xpc; do
    [[ -d "$SERVICE" ]] || continue
    /usr/bin/codesign --force --sign "$IDENTITY" --options runtime --timestamp=none "$SERVICE" \
        >>"$LOG_DIR/codesign.log" 2>&1 || { cat "$LOG_DIR/codesign.log" >&2; fail "Signing $(basename "$SERVICE") failed"; }
done
/usr/bin/codesign --force --sign "$IDENTITY" --options runtime --identifier "$BUNDLE_ID" --timestamp=none "$STAGING" \
    >>"$LOG_DIR/codesign.log" 2>&1 || { cat "$LOG_DIR/codesign.log" >&2; fail "Signing failed"; }
/usr/bin/codesign --verify --strict --deep "$STAGING" >>"$LOG_DIR/codesign.log" 2>&1 \
    || { cat "$LOG_DIR/codesign.log" >&2; fail "Signature verification failed"; }

rm -rf "$APP"
mv "$STAGING" "$APP" || fail "Could not move the staged app into place"
echo "  $APP — version $VERSION ($BUILD_NUMBER)"

# 5. Install in /Applications, replacing the previous build atomically.
RUN_APP="$APP"
if [[ "$INSTALL" == 1 ]]; then
    step "Installing $INSTALLED_APP"
    INSTALLING="/Applications/.Pluck.app.installing"
    rm -rf "$INSTALLING"
    /usr/bin/ditto "$APP" "$INSTALLING" || fail "Could not copy Pluck into /Applications"
    /usr/bin/codesign --verify --strict --deep "$INSTALLING" >/dev/null 2>&1 || { rm -rf "$INSTALLING"; fail "The installed copy failed signature verification"; }
    rm -rf "$INSTALLED_APP"
    mv "$INSTALLING" "$INSTALLED_APP" || fail "Could not move Pluck into /Applications"
    # Only the installed copy should be registered with Launch Services.
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP" >/dev/null 2>&1 || true
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$INSTALLED_APP" >/dev/null 2>&1 || true
    RUN_APP="$INSTALLED_APP"
    echo "  $INSTALLED_APP — version $VERSION ($BUILD_NUMBER)"
fi
EXECUTABLE="$RUN_APP/Contents/MacOS/Pluck"

# Optional developer tool, never inside Pluck.app.
if [[ "$BUILD_LAB" == 1 ]]; then
    build_scheme SelectionLab
    rm -rf "$DIST/SelectionLab.app"
    /usr/bin/ditto "$DERIVED_DATA/Build/Products/$CONFIGURATION/SelectionLab.app" "$DIST/SelectionLab.app"
    /usr/bin/codesign --force --sign - "$DIST/SelectionLab.app" >/dev/null 2>&1 || fail "Signing Selection Lab failed"
    echo "  $DIST/SelectionLab.app"
fi

[[ "$LAUNCH" == 1 ]] || exit 0

# 6. Launch as a real application bundle through Launch Services.
step "Launching"
/usr/bin/open -n "$RUN_APP" || fail "Launch Services could not open $RUN_APP"

# 7. Verify the process is up and is this bundle.
if [[ "$VERIFY" == 1 ]]; then
    step "Verifying launch"
    PID=""
    for _ in {1..50}; do
        PID="$(pgrep -f "^$EXECUTABLE\$" | head -1 || true)"
        [[ -n "$PID" ]] && break
        sleep 0.2
    done
    [[ -n "$PID" ]] || fail "Pluck did not start"
    sleep 1
    kill -0 "$PID" 2>/dev/null || fail "Pluck exited right after launch"
    INFO="$(/usr/bin/lsappinfo info -only bundleid "$PID" 2>/dev/null || true)"
    [[ "$INFO" == *"$BUNDLE_ID"* ]] || fail "Process $PID is not registered as $BUNDLE_ID"
    printf '\033[32m✓ Pluck is running (pid %s) from %s\033[0m\n' "$PID" "$RUN_APP"
fi

if [[ "$IDENTITY" == "-" ]]; then
    echo "  Note: ad-hoc builds need Accessibility re-approved after each rebuild."
    echo "        Pluck detects this and offers “Reset Pluck’s Entry” in its window."
fi

# 8. Optional log stream. Pluck never logs selected text or clipboard contents.
if [[ "$STREAM_LOGS" == 1 ]]; then
    step "Streaming Pluck logs (Control-C to stop)"
    exec /usr/bin/log stream --style compact --level info --predicate "subsystem == \"$BUNDLE_ID\""
fi
