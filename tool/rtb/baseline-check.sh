#!/usr/bin/env bash
# RTB Hermes Mobile — offline baseline: pub get, analyze, unit tests, debug APK. Never connects to Hermes.
# Run with low CPU priority on the production host:  cmd //c "start /belownormal /wait /b bash tool/rtb/baseline-check.sh <label>"
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; cd "$ROOT"
# shellcheck source=/dev/null
source tool/rtb/env.sh
LABEL="${1:-baseline}"; OUT="$ROOT/.toolchain/evidence/$LABEL"; mkdir -p "$OUT"
step() { local name="$1"; shift; local t0=$SECONDS; "$@" > "$OUT/$name.log" 2>&1; local ec=$?; echo "$name exit=$ec secs=$((SECONDS-t0))" | tee -a "$OUT/summary.txt"; return 0; }
: > "$OUT/summary.txt"; git rev-parse HEAD >> "$OUT/summary.txt"
step pub-get flutter pub get
step analyze flutter analyze --no-fatal-infos
# Windows tests are informational only (CRLF/path/file-locking noise); the regression gate is the
# Linux "Code Quality Checks" workflow. Set RTB_WINDOWS_TESTS=1 to run them here anyway.
[ "${RTB_WINDOWS_TESTS:-0}" = 1 ] && step test flutter test --concurrency=1 -x opt-in --reporter compact
step build-apk-debug flutter build apk --debug --flavor full
ls -la build/app/outputs/flutter-apk/ >> "$OUT/summary.txt" 2>&1
tail -3 "$OUT/test.log" >> "$OUT/summary.txt"; grep -cE 'error •' "$OUT/analyze.log" | sed 's/^/analyze errors: /' >> "$OUT/summary.txt"
cat "$OUT/summary.txt"
