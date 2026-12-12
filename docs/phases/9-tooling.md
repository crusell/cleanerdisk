# Phase 9 (part): release and perf-gate tooling, Updater

## Built
- `scripts/release.sh [--no-notarize]`: universal build through `bundle.sh` (Sparkle signed inside out, hardened runtime, `--timestamp`); fails on `get-task-allow`, a missing hardened runtime or a thin binary; notarises and staples the app and the DMG (profile `cshot-notary`), `spctl` on the DMG; versioned and unversioned DMG and zip; `generate_appcast --account cleanerdisk` with download prefix `https://github.com/crusell/cleanerdisk/releases/download/v<version>/`. A real release refuses to start while `SUPublicEDKey` is empty; `--no-notarize` then skips the appcast. `CODESIGN_IDENTITY` overrides the identity for rehearsals, `SKIP_APPCAST=1` leaves the feed out.
- `scripts/perf-gate.sh [--granted]` + `scripts/tools/perf_gate.py`: builds the release (falls back to ad hoc if `release.sh` fails), makes `build/fixtures/tree-1m` with `DiskFixture` if missing, runs the hidden flags, writes `docs/perf-results.md`. Medians of `RUNS` (default 5; launch 10 after one cold launch). `find` over the fixture is timed before each scan: the baseline row, and "n/a: scanner" on absolute scan rows when `find` takes over twice its clean figure (`CLEAN_FIND_SECONDS`, an estimate of 15 s; replace with a clean measurement). Idle memory with `footprint -p` 5 s after launch.
  - A flag not found as a literal in `Sources/` (`--bench-frames`, `--bench-idle`, `--bench-trash`, `--bench-dupes`, `--bench-photos` today), or a fixture without its `.json` manifest (`dupes-4g`, `photos-2k`), is **skipped**: never run, never a pass, never a failure. The binary is not searched: Swift keeps strings of 15 bytes or less (such as `--bench-hit`) inline in the code.
  - Benches whose output is not known yet are judged by their own exit status (0 = within budget), like the existing ones.
  - A bench that is in the build but prints no JSON (crash, timeout) fails. Home folder scan only with `--granted` (through `open -n -g -W --stdout`), so a bare run raises no privacy prompts.
  - Tests: `python3 -m unittest discover -s scripts/tools` (12), also in CI.
- `Sources/CleanerDisk/Updater.swift`: `SPUStandardUpdaterController`, no automatic downloads, `menuItem()` for "Check for Updates…" (the controller is its target and validates it). Not wired into `AppDelegate`.
- `scripts/Info.plist`: `SUPublicEDKey` empty with a placeholder comment, `SUEnableAutomaticChecks` false until the key exists, `SUAllowsAutomaticUpdates` false, no `LSUIElement`.
- `docs/RELEASING.md`.

## Rehearsal
`CODESIGN_IDENTITY=EA4949C7… scripts/release.sh --no-notarize` on Mac15,13: DMG and zip, versioned and unversioned, signed with hardened runtime and timestamp, universal. Appcast skipped (no key). **DMG 2,961,344 bytes (2.96 MB)**, zip 2.71 MB, app 5.1 MB.

Partial gate run (`--runs 1`, no fixtures, busy machine): idle memory 15.0 MB, snapshot p95 0.07 ms, hit p99 0.12 µs, bundle 5.1 MB, DMG 2.96 MB pass; launch median 209 ms (191 to 276) **fails** the 200 ms budget on this machine. The full gate with `tree-1m` was not run (6 GB fixture and many minutes behind Defender).

## Left out
- `measure.sh`: measuring is in `perf_gate.py`, so the runs can be skipped per flag and tested.
- Notarisation, the Sparkle key and publishing were not run (user and lead only).
- Wiring `Updater` into the app menu: the lead, after the move to `Sources/DiskApp`. Starting Sparkle while `SUPublicEDKey` is empty may show an error, so wire it once the key exists or guard it.
