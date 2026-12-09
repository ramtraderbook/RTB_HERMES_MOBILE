"""Focused checks for baseline-check.sh and install-toolchain.sh. Never installs."""
import hashlib
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RTB = ROOT / "tool" / "rtb"


class BaselineStepTest(unittest.TestCase):
    def test_step_exit_and_stale_test_log(self):
        with tempfile.TemporaryDirectory() as tmp:
            proc = subprocess.run(
                ["bash", "-c", r'''
set +e
source tool/rtb/baseline-check.sh
OUT="$1"
: > "$OUT/summary.txt"
echo STALE > "$OUT/test.log"
RTB_WINDOWS_TESTS=0 record_test_log true
echo "NOTE=$(grep -c 'test: not run' "$OUT/summary.txt")"
if [ -f "$OUT/test.log" ]; then echo STALE_PRESENT; else echo STALE_ABSENT; fi
step ok true
echo OK=$?
step failing false
echo FAIL=$?
echo STEP_FAIL=$STEP_FAIL
''', "bash", tmp],
                cwd=ROOT, capture_output=True, text=True, check=False)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("NOTE=1", proc.stdout)
        self.assertIn("STALE_ABSENT", proc.stdout)
        self.assertIn("OK=0", proc.stdout)
        self.assertIn("FAIL=1", proc.stdout)
        self.assertIn("STEP_FAIL=1", proc.stdout)

    def test_regression_gate_is_local_gate(self):
        text = (RTB / "baseline-check.sh").read_text(encoding="utf-8")
        self.assertIn("tool/rtb/local-gate.sh", text)
        self.assertNotIn("Code Quality Checks", text)


class ToolchainGuardTest(unittest.TestCase):
    def test_free_space_floor(self):
        proc = subprocess.run(
            ["bash", "-c", r'''
source tool/rtb/install-toolchain.sh
if require_free_kb . 0; then echo ZERO_OK; else echo ZERO_BAD; fi
if require_free_kb . 999999999999; then echo HUGE_OK; else echo HUGE_BAD; fi
'''],
            cwd=ROOT, capture_output=True, text=True, check=False)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("ZERO_OK", proc.stdout)
        self.assertIn("HUGE_BAD", proc.stdout)
        self.assertIn("below 10 GB", proc.stderr)

    def test_installs_and_validates_android_platform_37(self):
        text = (RTB / "install-toolchain.sh").read_text(encoding="utf-8")
        self.assertRegex(text, r'"\$SDKM"[^\n]*"platforms/android-37"')
        self.assertIn('[ -d "$ANDROID_HOME/platforms/android-37" ]', text)

    def test_pinned_hashes_match_local_zips(self):
        text = (RTB / "install-toolchain.sh").read_text(encoding="utf-8")
        pins = {}
        for var in ("JDK_SHA256", "CLT_SHA256", "FLUTTER_SHA256"):
            match = re.search(rf'{var}="([0-9a-f]{{64}})"', text)
            self.assertIsNotNone(match, var)
            pins[var] = match.group(1)
        self.assertIn("sha256sum -c -", text)
        self.assertRegex(text, r"Adoptium.*\.sha256\.txt")
        self.assertRegex(text, r"Android.*checksum")
        self.assertNotRegex(text, r"curl\b[^\n]*\.sha256\.txt")
        self.assertIn('require_free_kb "$ROOT"', text)
        # A clean checkout has no .toolchain/downloads. Hash a zip only when it is there.
        self._hash_present_zips(pins, ROOT / ".toolchain" / "downloads")
        self._hash_present_zips(pins, ROOT / ".toolchain" / "downloads-absent")

    def _hash_present_zips(self, pins, downloads):
        names = {"jdk.zip": "JDK_SHA256", "clt.zip": "CLT_SHA256", "flutter.zip": "FLUTTER_SHA256"}
        for name, var in names.items():
            path = downloads / name
            if not path.is_file():
                continue
            digest = hashlib.sha256()
            with path.open("rb") as handle:
                for chunk in iter(lambda: handle.read(1 << 20), b""):
                    digest.update(chunk)
            self.assertEqual(pins[var], digest.hexdigest(), name)


class ToolchainEnvironmentTest(unittest.TestCase):
    def test_explicit_toolchain_directory_keeps_sdk_and_caches_together(self):
        with tempfile.TemporaryDirectory(prefix="rtb toolchain ") as directory:
            toolchain = Path(directory).as_posix()
            proc = subprocess.run(
                ["bash", "-c", r'''
RTB_TOOLCHAIN_DIR="$1" source tool/rtb/env.sh
printf '%s\n' "$FLUTTER_ROOT" "$JAVA_HOME" "$ANDROID_HOME" "$ANDROID_USER_HOME" "$GRADLE_USER_HOME" "$PUB_CACHE"
''', "bash", toolchain], cwd=ROOT, capture_output=True, text=True, check=False)
        startup = subprocess.run(
            ["bash", "-c", ":"], cwd=ROOT, capture_output=True, text=True, check=True,
        )
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(proc.stderr, startup.stderr)
        self.assertEqual(proc.stdout.splitlines(), [
            f"{toolchain}/{name}" for name in (
                "flutter", "jdk", "android-sdk", "android-user", "gradle", "pub-cache",
            )
        ])


class LocalGateTest(unittest.TestCase):
    def test_discovers_rtb_tests_from_repo_root(self):
        text = (RTB / "local-gate.sh").read_text(encoding="utf-8")
        self.assertIn('python -m unittest discover -s tool/rtb -p "test_*.py"', text)


if __name__ == "__main__":
    unittest.main()
