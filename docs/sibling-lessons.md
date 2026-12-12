# Lessons from sibling apps

## CleanerSnap
- Layout: pure core library (Sources/SnapCore, no AppKit, most tests) + app target + fixture target for benchmarks. Package.swift tools 6.2, .macOS(.v26), Sparkle `exact: "2.10.1"` only dependency, `.defaultIsolation(MainActor.self)` on app targets.
- Info.plist in scripts/Info.plist; edit with sed, not plutil. Bump CFBundleShortVersionString AND CFBundleVersion every release.
- scripts/bundle.sh builds+signs (SIGN_FLAGS="-o runtime --timestamp"); scripts/release.sh: universal build, notarize+staple app and DMG, versioned/unversioned DMG/zip, appcast.xml. Upload all five; re-download and compare. docs/RELEASING.md.
- Sparkle: SUFeedURL = releases/latest/download/appcast.xml; private key in login keychain (`generate_keys --account <app>`); export backup at once.
- Perf gate: hidden `--bench-*` args print JSON; scripts/perf-gate.sh writes docs/perf-results.md. Grant-needing benches: `open -n -g -W --stdout ...` the signed .app (bare shell has no Full Disk Access).
- TCC grants follow the signature: test Developer ID builds from the same path.
- CI: build+test only, no keys. Releases built on the Mac.
- Onboarding window (Onboarding.swift) polls for the grant, drops floating level after System Settings. Set window.initialFirstResponder in Settings.
- Bit us: release while Mac locked = empty bench; plutil churn; forgetting CFBundleVersion.

## CleanerSharing
- bundle.sh: sign Sparkle inside-out (Downloader.xpc with --preserve-metadata=entitlements, Autoupdate, Updater.app, framework, app); end with `codesign --verify --strict --deep`. Dev and release teams differ; TCC grants tied to signature; `tccutil reset <service> <bundle id>` when stuck.
- release.sh: fail on get-task-allow; notarize+staple app and DMG (profile cshot-notary); versioned+unversioned DMG/zip; `generate_appcast --account <app>`.
- Permission "Allow" button: trigger the system listing, then open the exact pane via x-apple.systempreferences URL (Sources/CleanerSharing/SystemSettings.swift). For Full Disk Access: Privacy_AllFiles. Re-check on app activation (nothing notifies on grant).
- Welcome guide shows while a permission is missing or until onboardingSeen; `-onboardingSeen YES` skips it in tests.
- Core target with Swift Testing tests; app target Swift 6 with .defaultIsolation(MainActor.self).
- Release checklist: bump, test, commit, release.sh, push main+tag, `gh release create` with 5 files, compare public downloads (size, hash), tell website session version, user-visible notes, DMG size.
- AppKit: borderless panels at screen top get pushed under the menu bar; override constrainFrameRect.

## CleanerEdit
- Sparkle compares the build number; keep both versions in one place.
- CI macos-26: newest Xcode 26.6 (no Xcode-27-only APIs); screen is 1x, so pixel/point tolerances can fail. Check CI before tagging.
- Cold start: heavy setup on background threads, lazy UI, window at saved size. Bare AppKit ~157 ms; measure against that.
- Metal: a CAMetalLayer-backed view never got updateLayer; schedule own frames. Test empty state and first launch with each setting on.
- Perf gate: median of several runs; Microsoft Defender skews file-scan timings (compare with a baseline tool on the same machine or mark "n/a: scanner").
- Workflow per phase: implement, /simplify, /code-review high, test gate, merge. Notes in docs/phases/. Keep a flaky-test list.

## CleanerShot
- Release identity "Developer ID Application: Cristoffer Crusell (W6GD3S4634)"; dev team YT8YU4YNZK; notary profile cshot-notary. Re-sign Sparkle XPC/Autoupdate/Updater.app inside-out with hardened runtime; `spctl` the DMG.
- Updater wrapper ~20 lines (CShot/App/Updater.swift). Pin Sparkle. Unsandboxed: no SUEnableInstallerLauncherService.
- After publishing: appcast version and both DMG URLs return 200.
- Icon drawn in code: design/icon/render.swift renders all sizes; preview.png in README.
- Non-key panels: override acceptsFirstMouse; don't hold controllers unowned in overlays; ForEach over identified items, not indices.
- Thumbnails: CGImageSourceCreateThumbnailAtIndex off main, max ~400 px; `.scaledToFit`.
- UI tests from code: build sources minus @main + small main.swift; capture with `screencapture -l <windowNumber>` (works while locked). `cacheDisplay` is blank for Liquid Glass. Set CFFIXED_USER_HOME on test runs; disable Sparkle in test copies.
- Public repo hygiene: gitignore keys and .claude; no hosts/tokens/employer names; docs/SECURITY.md early; README, docs/ARCHITECTURE.md, gitignored primer.md current.

## Website (cleanerapps.dev) constraints for CleanerDisk
- Slug /disk/; repo must be public; download URL https://github.com/crusell/cleanerdisk/releases/latest/download/CleanerDisk.dmg.
- Icon idea: flat colour field + white drawing + ONE live object in a contrasting colour. Fields taken: blue #2b62f3, coral #f2503b, green #10a562, violet #6f1dcb. Accents used: red #f23d4c, purple #8a61fe, yellow #ffc83d, ink #0e0f12. New field must be distinct (teal, orange, deep pink...) and pass AA 4.5:1 with white text. Send a 512 px PNG.
- releases.json: {"page":"disk","name":"CleanerDisk","repo":"cleanerdisk","size":"X.X MB","releases":[{"version":"…","date":"D Month 2026","notes":["…"]}]}. Decimal MB; one plain sentence per note; "[Beta]" gives a badge.
- Copy: UK English, sentence case, no hype, no em dashes, no "not X but Y", no slogans in threes, no performance claims unless measured. Give "Left out on purpose" and honest limits.
- Facts needed: one-line what it does, features, shortcuts, permissions (what works without Full Disk Access), privacy (network use besides Sparkle?), left out, limits, deletion (Trash only), DMG size, version.
- Start page is built for four apps: a fifth is a design change the website session takes to the user.
