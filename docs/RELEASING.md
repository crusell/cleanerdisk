# Releasing

Releases are signed with Developer ID, notarised and built on the maintainer's Mac. CI has no signing keys.

## One-time setup

1. **Sparkle update key (EdDSA), made once (done 2026-12-13; the public key is in `scripts/Info.plist`).** In the login keychain, account `cleanerdisk`:

   ```bash
   .build/artifacts/sparkle/Sparkle/bin/generate_keys --account cleanerdisk
   ```

   Put the printed public key in `scripts/Info.plist` as `SUPublicEDKey` (it is an empty placeholder until then, and `release.sh` refuses a real release while it is empty), and set `SUEnableAutomaticChecks` to `<true/>` (a scheduled check while the app runs; PLAN 1.5). The app does not start Sparkle while the key is empty (`Updater.shared` is nil, Check for Updates… and the Settings controls are disabled); with the key in place it starts at launch with no code change. Back the private key up at once, outside the repo, and keep the file somewhere safe such as a password manager:

   ```bash
   .build/artifacts/sparkle/Sparkle/bin/generate_keys --account cleanerdisk -x ~/Documents/cleanerdisk-sparkle.key
   ```

   Without it no installed copy can ever be updated.
2. A **Developer ID Application** certificate (team `W6GD3S4634`) in the login keychain.
3. Notarisation credentials in the keychain, with an app-specific password from account.apple.com:

   ```bash
   xcrun notarytool store-credentials cshot-notary --apple-id <apple-id> --team-id W6GD3S4634
   ```

## Each release

1. Bump **both** versions in `scripts/Info.plist` with `sed`, not `plutil` (Sparkle compares the build number, so it must always go up):

   ```bash
   sed -i '' -e 's|<key>CFBundleShortVersionString</key><string>[^<]*<|<key>CFBundleShortVersionString</key><string>0.1.1<|' \
     -e 's|<key>CFBundleVersion</key><string>[^<]*<|<key>CFBundleVersion</key><string>2<|' scripts/Info.plist
   ```
2. `swift build && swift test`, and `python3 -m unittest discover -s scripts/tools`.
3. `scripts/perf-gate.sh` with the screen unlocked (add `--granted` from a session where the app has Full Disk Access). It must exit 0; commit `docs/perf-results.md`.
4. Commit, push `main`, and wait for CI to be green.
5. `scripts/release.sh`: universal build, Sparkle signed inside out with hardened runtime, fails on `get-task-allow`, notarises and staples the app and the DMG, `spctl` checks the DMG, and writes to `build/release/`:
   `CleanerDisk-<version>.dmg`, `CleanerDisk-<version>.zip`, `CleanerDisk.dmg`, `CleanerDisk.zip`, `appcast.xml`.
   `scripts/release.sh --no-notarize` is the rehearsal: no notarisation, and no appcast while the key is missing. `CODESIGN_IDENTITY=-` (or another identity) signs differently for a rehearsal.
6. Tag and publish (five files, marked latest):

   ```bash
   git tag v<version> && git push origin v<version>
   cd build/release && gh release create v<version> --latest --title "CleanerDisk <version>" --notes "<notes>" \
     CleanerDisk-<version>.dmg CleanerDisk-<version>.zip CleanerDisk.dmg CleanerDisk.zip appcast.xml
   ```
7. Download the public files again and compare size and hash with `build/release/`:

   ```bash
   for f in CleanerDisk.dmg CleanerDisk-<version>.dmg; do
     curl -sL -o /tmp/$f https://github.com/crusell/cleanerdisk/releases/latest/download/$f
     shasum -a 256 /tmp/$f build/release/$f; stat -f '%z %N' /tmp/$f build/release/$f
   done
   ```
8. Check that these return 200 and that the appcast names the new version:
   `https://github.com/crusell/cleanerdisk/releases/latest/download/appcast.xml`,
   `https://github.com/crusell/cleanerdisk/releases/latest/download/CleanerDisk.dmg`,
   `https://github.com/crusell/cleanerdisk/releases/download/v<version>/CleanerDisk-<version>.zip` (`curl -sIL -o /dev/null -w '%{http_code}\n' <url>`).
9. Tell the "Cleaner App website" session: version, user-visible notes (one plain sentence each), DMG size in decimal MB, and the facts list in STORY.md.

## Updates

Installed apps check `https://github.com/crusell/cleanerdisk/releases/latest/download/appcast.xml`, only while the app runs. Nothing is downloaded in the background (`SUAllowsAutomaticUpdates` is off). Sparkle verifies the EdDSA signature on the zip before installing.
