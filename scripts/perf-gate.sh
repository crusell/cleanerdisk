#!/bin/sh
# Builds the release, measures it and writes docs/perf-results.md (PLAN 7). Replaces build/release.
# Usage: scripts/perf-gate.sh [--granted]
#   --granted  also scan the home folder; run from a session where the app has Full Disk Access.
#   RUNS=N     medians of N runs (default 5). A tree-1m scan behind an on-access scanner can take minutes per run.
# Exit status 0 if nothing fails. Skipped rows (flag not in this build, fixture or grant missing) do not fail the gate.
set -eu
cd "$(dirname "$0")/.."
OUT=build/release
FIXTURES=build/fixtures

SIGNED="Developer ID, not notarised"
if ! SKIP_APPCAST=1 scripts/release.sh --no-notarize; then
    echo "release.sh failed; measuring an ad hoc signed bundle instead" >&2
    SIGNED="ad hoc, as release.sh failed"
    rm -rf "$OUT" && mkdir -p "$OUT"
    BUNDLE_APP="$OUT/CleanerDisk.app" CODESIGN_IDENTITY=- BUILD_FLAGS="--arch arm64 --arch x86_64" scripts/bundle.sh
fi
mkdir -p "$FIXTURES"
swift build -c release --product DiskFixture
# DiskFixture leaves a finished tree alone and refuses with less than 20 GB free.
"$(swift build -c release --show-bin-path)/DiskFixture" --tree 1m --out "$FIXTURES/tree-1m" ||
    echo "no tree-1m fixture; its rows are skipped" >&2

MACHINE="$(sysctl -n hw.model) ($(sysctl -n machdep.cpu.brand_string)), macOS $(sw_vers -productVersion)"
python3 -I scripts/tools/perf_gate.py "$OUT/CleanerDisk.app" "$FIXTURES" docs/perf-results.md \
    --runs "${RUNS:-5}" --machine "$MACHINE" --signing "$SIGNED" "$@"
