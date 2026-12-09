#!/usr/bin/env bash
# RTB local regression gate. GitHub is storage and version control only:
# GitHub Actions is disabled for this repository (owner decision, 2026-11-25),
# so this script replaces the "Code Quality Checks" workflow on the build host.
#
# Usage: bash tool/rtb/local-gate.sh [label] [--quick]
#   --quick skips the full Flutter test suite (use only for docs/tooling slices).
# Run at low priority on the production host:
#   cmd //c "start /belownormal /wait /b bash tool/rtb/local-gate.sh <label>"
# Evidence: .toolchain/evidence/gate-<label>/ (summary.txt + one log per step).
# Exit 0 only when every step passed. Not available locally (no Docker):
# the Gitleaks/TruffleHog history scans and REUSE lint; they are reported as SKIP.
set -uo pipefail
cd "$(dirname "$0")/../.."
LABEL="${1:-$(git rev-parse --short HEAD)}"
if [[ ! "$LABEL" =~ ^[A-Za-z0-9_-]+$ ]]; then
  echo "Invalid label" >&2; exit 2
fi
QUICK=0; [ "${2:-}" = "--quick" ] && QUICK=1
# A fresh linked worktree has its own evidence, but no installed SDKs.
GATE_TC="$PWD/.toolchain"
if [ ! -d "$GATE_TC/flutter/bin" ]; then
  TOPLEVEL="$(git rev-parse --show-toplevel)" || exit 1
  COMMON_DIR="$(git rev-parse --path-format=absolute --git-common-dir)" || exit 1
  SHARED_TC="$(dirname "$COMMON_DIR")/.toolchain"
  if [ "$COMMON_DIR" != "$TOPLEVEL/.git" ] && [ -d "$SHARED_TC/flutter/bin" ]; then
    # Git for Windows prints C:/..., which would split Bash's colon-delimited PATH.
    GATE_TC="$(cd "$SHARED_TC" && pwd -P)" || exit 1
  fi
fi
# shellcheck disable=SC1091
RTB_TOOLCHAIN_DIR="$GATE_TC" source tool/rtb/env.sh || exit 1
OUT=".toolchain/evidence/gate-$LABEL"
mkdir -p "$(dirname "$OUT")" || exit 1
mkdir "$OUT" || exit 1
FAIL=0
step() {
  local name="$1"; shift
  local t0=$SECONDS
  if "$@" >"$OUT/$name.log" 2>&1; then
    echo "PASS $name secs=$((SECONDS - t0))" | tee -a "$OUT/summary.txt"
  else
    echo "FAIL $name exit=$? secs=$((SECONDS - t0))" | tee -a "$OUT/summary.txt"
    FAIL=1
  fi
}
skip() { echo "SKIP $1 ($2)" | tee -a "$OUT/summary.txt"; }

echo "gate $LABEL at $(git rev-parse HEAD) dirty=$(git status --porcelain | wc -l)" | tee "$OUT/summary.txt"
# Windows has no python3; a repo-local shim keeps machine PATH untouched.
mkdir -p .toolchain/shim && printf '#!/usr/bin/env bash
exec python "$@"
' > .toolchain/shim/python3 && chmod +x .toolchain/shim/python3
export PATH="$PWD/.toolchain/shim:$PATH"
# Python subprocess cannot run dart.bat on Windows: put the real dart.exe first.
FLUTTER_BIN="$(dirname "$(command -v flutter)")"
DART_SDK_BIN="$FLUTTER_BIN/cache/dart-sdk/bin"
[ -d "$DART_SDK_BIN" ] && export PATH="$DART_SDK_BIN:$PATH"
step pub-get flutter pub get --enforce-lockfile
step gen-l10n bash -c 'flutter gen-l10n && git diff --exit-code -- lib/l10n/app_localizations.dart lib/l10n/app_localizations_en.dart lib/l10n/app_localizations_es.dart'
step gradle-wrapper bash -c 'echo "76805e32c009c0cf0dd5d206bddc9fb22ea42e84db904b764f3047de095493f3  android/gradle/wrapper/gradle-wrapper.jar" | sha256sum -c -'
# SBOM reflects the engine of the toolchain that builds RTB releases (this host),
# not the retired GitHub CI pin.
ENGINE_VERSION="$(cat "$FLUTTER_BIN/internal/engine.version")"
FLUTTER_PREBUILT_ENGINE_VERSION="$ENGINE_VERSION" \
  step sbom bash -c './tool/sbom/generate.sh && git diff --ignore-cr-at-eol --exit-code -- sbom'
# Upstream Python tests assume Linux; failures listed as "py: <id>" in
# tool/rtb/known-windows-failures.txt (verified on main) are tolerated.
step python-tests-raw bash -c "python -m unittest discover -s test -p '*_test.py'; true"
grep -E "^(ERROR|FAIL): " "$OUT/python-tests-raw.log" | sed -E 's/^(ERROR|FAIL): /py: /; s/ \(mutation=.*\)$//' | sort -u > "$OUT/python-failing.txt"
grep -vxF -f <(grep "^py: " tool/rtb/known-windows-failures.txt) "$OUT/python-failing.txt" > "$OUT/python-new-failures.txt" || true
if [ -s "$OUT/python-new-failures.txt" ]; then
  echo "FAIL python-tests new_failures=$(wc -l < "$OUT/python-new-failures.txt")" | tee -a "$OUT/summary.txt"; FAIL=1
elif ! grep -qE "^Ran [0-9]+ tests" "$OUT/python-tests-raw.log"; then
  echo "FAIL python-tests (no summary)" | tee -a "$OUT/summary.txt"; FAIL=1
else
  echo "PASS python-tests known_windows_failures=$(wc -l < "$OUT/python-failing.txt")" | tee -a "$OUT/summary.txt"
fi
step rtb-tool-tests python -m unittest discover -s tool/rtb -p "test_*.py"
# Server-side RTB plugins (F5 memory bridge, F6 policy) with the Hermes venv, so
# FastAPI router tests run instead of being skipped.
HERMES_PY="${LOCALAPPDATA:-}/hermes/hermes-agent/venv/Scripts/python.exe"
step bridge-memory-tests bash -c "cd bridge/rtb_memory_bridge && PYTHONDONTWRITEBYTECODE=1 \"$HERMES_PY\" -m unittest discover -s tests -t . 2>&1 | tee /dev/stderr | grep -qE '^OK' && ! PYTHONDONTWRITEBYTECODE=1 \"$HERMES_PY\" -m unittest tests.test_dashboard_router -v 2>&1 | grep -q 'skipped'"
step bridge-policy-tests bash -c "cd bridge/rtb_orchestration_policy && PYTHONDONTWRITEBYTECODE=1 \"$HERMES_PY\" -m unittest discover -s tests -t . 2>&1 | tee /dev/stderr | grep -qE '^OK'"
step analyze flutter analyze --fatal-infos
step secret-history-scan python tool/rtb/secret_scan.py --allow tool/rtb/secret-scan-allow.txt
# Scan only this worktree's evidence, never the shared toolchain's evidence.
step secret-evidence-scan python tool/rtb/secret_scan.py --evidence .toolchain/evidence --allow tool/rtb/secret-scan-allow.txt
skip reuse-lint "not installed in the repo toolchain"
if [ "$QUICK" = 1 ]; then
  skip flutter-tests "--quick"
else
  # Tests that fail on Windows only (they pass on Linux and fail on main too)
  # are listed in tool/rtb/known-windows-failures.txt; any OTHER failure fails.
  step flutter-tests-raw bash -c 'flutter test --concurrency=1 -x opt-in --reporter=expanded; true'
  grep -E "\[E\]$" "$OUT/flutter-tests-raw.log" | sed -E "s/^[0-9:]+ \+[0-9]+[^:]*: //; s|.*/test/|test/|; s/ \[E\]$//" | sort -u > "$OUT/failing-tests.txt"
  grep -vxF -f <(grep -v "^#" tool/rtb/known-windows-failures.txt) "$OUT/failing-tests.txt" > "$OUT/new-failures.txt" || true
  if [ -s "$OUT/new-failures.txt" ]; then
    echo "FAIL flutter-tests new_failures=$(wc -l < "$OUT/new-failures.txt") known=$(($(wc -l < "$OUT/failing-tests.txt") - $(wc -l < "$OUT/new-failures.txt")))" | tee -a "$OUT/summary.txt"; FAIL=1
  elif ! tail -c 4000 "$OUT/flutter-tests-raw.log" | tr '
' '
' | grep -qE "(All tests passed!|Some tests failed\.)$"; then
    # A run that was cut short (killed, crashed) has progress lines but no final verdict.
    echo "FAIL flutter-tests (run did not finish: no final summary line)" | tee -a "$OUT/summary.txt"; FAIL=1
  else
    echo "PASS flutter-tests known_windows_failures=$(wc -l < "$OUT/failing-tests.txt")" | tee -a "$OUT/summary.txt"
  fi
fi
echo "GATE $([ $FAIL = 0 ] && echo PASS || echo FAIL)" | tee -a "$OUT/summary.txt"
exit $FAIL
