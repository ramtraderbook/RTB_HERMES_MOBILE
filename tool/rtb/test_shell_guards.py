"""Focused checks for baseline-check.sh and install-toolchain.sh. Never installs."""
import hashlib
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

    def test_pinned_hashes_match_local_zips(self):
        text = (RTB / "install-toolchain.sh").read_text(encoding="utf-8")
        downloads = ROOT / ".toolchain" / "downloads"
        for name, var in (("jdk.zip", "JDK_SHA256"), ("clt.zip", "CLT_SHA256")):
            digest = hashlib.sha256()
            with (downloads / name).open("rb") as handle:
                for chunk in iter(lambda: handle.read(1 << 20), b""):
                    digest.update(chunk)
            pin = digest.hexdigest()
            self.assertIn(f'{var}="{pin}"', text)
        self.assertNotIn(".sha256.txt", text)
        self.assertIn('require_free_kb "$ROOT"', text)


class LocalGateTest(unittest.TestCase):
    def test_discovers_rtb_tests_from_repo_root(self):
        text = (RTB / "local-gate.sh").read_text(encoding="utf-8")
        self.assertIn('python -m unittest discover -s tool/rtb -p "test_*.py"', text)


if __name__ == "__main__":
    unittest.main()
