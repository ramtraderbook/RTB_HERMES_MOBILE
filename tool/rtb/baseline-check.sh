#!/usr/bin/env bash
# RTB Hermes Mobile — offline baseline: pub get, analyze, unit tests, debug APK. Never connects to Hermes.
# Run with low CPU priority on the production host:  cmd //c "start /belownormal /wait /b bash tool/rtb/baseline-check.sh <label>"
set -uo pipefail
STEP_FAIL=0
step() {
  local name="$1"; shift
  local t0=$SECONDS
  "$@" > "$OUT/$name.log" 2>&1
  local ec=$?
  echo "$name exit=$ec secs=$((SECONDS-t0))" | tee -a "$OUT/summary.txt"
  if [ "$ec" -ne 0 ] && [ "$STEP_FAIL" -eq 0 ]; then STEP_FAIL=$ec; fi
  return "$ec"
}

# Removes a leftover test.log before an optional test step, then records only
# a log this run produced.
record_test_log() {
  rm -f "$OUT/test.log"
  if [ "${RTB_WINDOWS_TESTS:-0}" = 1 ]; then
    step test "$@"
  fi
  if [ -f "$OUT/test.log" ]; then
    tail -3 "$OUT/test.log" >> "$OUT/summary.txt"
  else
    echo "test: not run" >> "$OUT/summary.txt"
  fi
}

main() {
  local ROOT
  ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
  cd "$ROOT"
  # shellcheck source=/dev/null
  source tool/rtb/env.sh
  local LABEL="${1:-baseline}"
  OUT="$ROOT/.toolchain/evidence/$LABEL"
  mkdir -p "$OUT"
  STEP_FAIL=0
  : > "$OUT/summary.txt"
  git rev-parse HEAD >> "$OUT/summary.txt"
  step pub-get flutter pub get
  step analyze flutter analyze --no-fatal-infos
  # Windows tests are informational only (CRLF/path/file-locking noise); the regression gate is the
  # Linux "Code Quality Checks" workflow. Set RTB_WINDOWS_TESTS=1 to run them here anyway.
  record_test_log flutter test --concurrency=1 -x opt-in --reporter compact
  step build-apk-debug flutter build apk --debug --flavor full
  ls -la build/app/outputs/flutter-apk/ >> "$OUT/summary.txt" 2>&1
  grep -cE 'error •' "$OUT/analyze.log" | sed 's/^/analyze errors: /' >> "$OUT/summary.txt"
  cat "$OUT/summary.txt"
  return "$STEP_FAIL"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
  exit $?
fi
