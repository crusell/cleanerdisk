#!/bin/sh
# Builds build/CleanerDisk.app. Signed with a real identity by default, because Full Disk Access follows the
# signature: an ad hoc signature makes macOS forget the grant on every rebuild. CODESIGN_IDENTITY=- signs ad hoc (CI).
# Also used by release.sh, which sets:
#   BUNDLE_APP=<output .app>  CODESIGN_IDENTITY=<identity>
#   BUILD_FLAGS="--arch arm64 --arch x86_64"  SIGN_FLAGS="-o runtime --timestamp"
set -eu
cd "$(dirname "$0")/.."
IDENTITY="${CODESIGN_IDENTITY:-Apple Development}"
# Not plain APP: it is removed with rm -rf below, and a stray APP in the environment must not pick the path.
APP="${BUNDLE_APP:-build/CleanerDisk.app}"
BUILD_FLAGS="${BUILD_FLAGS:-}"
SIGN_FLAGS="${SIGN_FLAGS:-}"
# shellcheck disable=SC2086
swift build -c release --product CleanerDisk $BUILD_FLAGS
# shellcheck disable=SC2086
BIN="$(swift build -c release $BUILD_FLAGS --show-bin-path)"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp scripts/Info.plist "$APP/Contents/Info.plist"
cp design/icon/AppIcon.icns "$APP/Contents/Resources/"
cp "$BIN/CleanerDisk" "$APP/Contents/MacOS/"
# ditto keeps the framework's symlinks, which its signature depends on.
SPARKLE=.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework
ditto "$SPARKLE" "$APP/Contents/Frameworks/Sparkle.framework"
install_name_tool -add_rpath @executable_path/../Frameworks "$APP/Contents/MacOS/CleanerDisk"

# Sparkle's helpers ship with Sparkle's signature; re-sign inside-out with ours, the app last.
sp="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
# shellcheck disable=SC2086
sign() { codesign --force --sign "$IDENTITY" $SIGN_FLAGS "$@"; }
sign "$sp/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$sp/XPCServices/Downloader.xpc"
sign "$sp/Autoupdate"
sign "$sp/Updater.app"
sign "$APP/Contents/Frameworks/Sparkle.framework"
sign --entitlements scripts/CleanerDisk.entitlements "$APP"
codesign --verify --strict --deep "$APP"
echo "Built $APP"
