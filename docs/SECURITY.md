# Security and privacy

CleanerDisk reads a whole disk, so it is built to need as little trust as possible.

## What it does and does not do

- **Reads names and sizes.** File contents are read only by the duplicate finders, only after you press Find, and never for files that live only in iCloud (opening them would download them).
- **Nothing is deleted by the app.** Things you choose go to the Trash, one by one, through macOS. There is no code path that erases a file, empties the Trash, asks for an administrator password or runs anything as root.
- **Network only for updates.** Sparkle checks `appcast.xml` on GitHub Releases. No system profile is sent. Updates are verified with an EdDSA signature and Apple's notarisation before installing. Nothing else uses the network.
- **One subprocess.** `/usr/bin/tmutil listlocalsnapshots /` lists the Time Machine snapshots on the disk.
- **No telemetry, no analytics, no accounts.** Nothing is written anywhere except the app's own settings.
- **One third-party library: [Sparkle](https://sparkle-project.org)** (pinned version). Everything else is Apple frameworks.

## Not sandboxed

An app that reads a whole disk cannot run in the App Sandbox. It uses the Hardened Runtime (no JIT, no unsigned code loading, no DYLD injection) and has no entitlements beyond it. Release builds do not carry `get-task-allow`.

## macOS permissions

| Permission | Why | Without it |
|---|---|---|
| Full Disk Access (optional) | Read folders macOS protects, such as Mail and Messages | Those folders are shown as not read and the bar still adds up |
| Desktop, Documents, Downloads, removable and network volumes | macOS may ask once per place during a scan without Full Disk Access | A denied place is shown as not read |

## Distribution

Releases are signed with a Developer ID certificate and notarised by Apple. Verify a download with:

```bash
codesign -dv --verbose=2 /Applications/CleanerDisk.app && spctl -a -vv /Applications/CleanerDisk.app
```

## Reporting a vulnerability

Please open a private security advisory on [GitHub](https://github.com/crusell/cleanerdisk/security/advisories/new) rather than a public issue.
