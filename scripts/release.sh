#!/bin/zsh
# Builds a Developer ID signed, notarised CleanerDisk.dmg + CleanerDisk.zip and appcast.xml in build/release/.
# Usage: scripts/release.sh [--no-notarize]
#   --no-notarize  rehearsal: no notarisation, no stapling, no spctl; the appcast is skipped while SUPublicEDKey is empty.
#   CODESIGN_IDENTITY=<identity or -> signs with another identity (rehearsal only).
#   SKIP_APPCAST=1 leaves out the update feed, which needs the Sparkle key (perf-gate.sh sets it).
# One-time setup (docs/RELEASING.md): Developer ID Application certificate in the login keychain, the Sparkle key
# (account cleanerdisk) in the login keychain, and
#   xcrun notarytool store-credentials cshot-notary --apple-id <id> --team-id W6GD3S4634
set -euo pipefail
cd "$(dirname "$0")/.."

TEAM=W6GD3S4634
PROFILE=cshot-notary
ACCOUNT=cleanerdisk
REPO=https://github.com/crusell/cleanerdisk
OUT=build/release
APP=$OUT/CleanerDisk.app
ID=${CODESIGN_IDENTITY:-"Developer ID Application: Cristoffer Crusell ($TEAM)"}
mode=${1:-}
[[ -z $mode || $mode == --no-notarize ]] || { echo "usage: scripts/release.sh [--no-notarize]"; exit 2; }

key=$(sed -n 's|.*<key>SUPublicEDKey</key><string>\([^<]*\)</string>.*|\1|p' scripts/Info.plist)
appcast=yes
if [[ -n ${SKIP_APPCAST:-} ]]; then
  appcast=
elif [[ -z $key ]]; then
  [[ $mode == --no-notarize ]] || { echo "SUPublicEDKey is empty in scripts/Info.plist; see docs/RELEASING.md"; exit 1; }
  echo "SUPublicEDKey is empty: skipping the appcast (rehearsal)"
  appcast=
fi

rm -rf $OUT && mkdir -p $OUT
BUNDLE_APP=$APP CODESIGN_IDENTITY=$ID BUILD_FLAGS="--arch arm64 --arch x86_64" SIGN_FLAGS="-o runtime --timestamp" scripts/bundle.sh

# Captured first: grep -q closing the pipe early would fail the pipeline under pipefail.
entitlements=$(codesign -d --entitlements - $APP 2>/dev/null)
[[ $entitlements != *get-task-allow* ]] || { echo "get-task-allow present"; exit 1; }
[[ $entitlements == *photos-library* ]] || { echo "photos-library entitlement missing"; exit 1; }
[[ $(codesign -dv $APP 2>&1) == *"(runtime)"* ]] || { echo "hardened runtime missing"; exit 1; }
archs=$(lipo -archs $APP/Contents/MacOS/CleanerDisk)
[[ $archs == *arm64* && $archs == *x86_64* ]] || { echo "not universal: $archs"; exit 1; }
version=$(defaults read "$PWD/$APP/Contents/Info.plist" CFBundleShortVersionString)

submit() { xcrun notarytool submit "$1" --keychain-profile $PROFILE --wait; }

if [[ $mode != --no-notarize ]]; then
  ditto -c -k --keepParent $APP $OUT/upload.zip
  submit $OUT/upload.zip
  rm $OUT/upload.zip
  xcrun stapler staple $APP
fi

# Zip of the stapled app, and a DMG with an Applications shortcut.
ditto -c -k --keepParent $APP "$OUT/CleanerDisk-$version.zip"
stage=$(mktemp -d)
ditto $APP $stage/CleanerDisk.app
ln -s /Applications $stage/Applications
hdiutil create -quiet -volname CleanerDisk -srcfolder $stage -format UDZO "$OUT/CleanerDisk-$version.dmg"
rm -rf $stage
codesign --sign "$ID" --timestamp "$OUT/CleanerDisk-$version.dmg"

if [[ $mode != --no-notarize ]]; then
  submit "$OUT/CleanerDisk-$version.dmg"
  xcrun stapler staple "$OUT/CleanerDisk-$version.dmg"
  spctl -a -vv -t install "$OUT/CleanerDisk-$version.dmg"
fi

# Sparkle feed: one item pointing at this release's zip, signed with the EdDSA key in the login keychain
# (account cleanerdisk). Uploaded as a release asset; SUFeedURL points at the latest one.
if [[ -n $appcast ]]; then
  feed=$(mktemp -d)
  cp "$OUT/CleanerDisk-$version.zip" $feed/
  .build/artifacts/sparkle/Sparkle/bin/generate_appcast --account $ACCOUNT \
    --download-url-prefix "$REPO/releases/download/v$version/" \
    --full-release-notes-url "$REPO/releases/tag/v$version" \
    --link $REPO -o $OUT/appcast.xml $feed
  rm -rf $feed
fi

# Stable names for the "latest" link: github.com/crusell/cleanerdisk/releases/latest/download/CleanerDisk.dmg
cp "$OUT/CleanerDisk-$version.dmg" $OUT/CleanerDisk.dmg
cp "$OUT/CleanerDisk-$version.zip" $OUT/CleanerDisk.zip
ls -l $OUT
echo "DMG: $(stat -f %z $OUT/CleanerDisk.dmg) bytes"
