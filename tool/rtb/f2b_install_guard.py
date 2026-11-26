"""F2 batch 2: install the Dashboard launch guard in the launcher (.vbs).

Usage:
  python tool/rtb/f2b_install_guard.py <backup dir>              apply
  python tool/rtb/f2b_install_guard.py <backup dir> --rollback   restore

Apply: copies the .vbs into <backup dir>/dashboard-service/ with its SHA-256,
installs dashboard_guard.py as rtb_dashboard_guard.py next to the .vbs,
replaces the stale Tailscale-IP wait loop with a guard call that quits with
the guard's exit code, writes atomically and verifies. No process is
restarted; the guard takes effect at the next real start. Any failure after
the backup restores the original .vbs and removes the guard.
"""
import hashlib
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

HOME = Path(os.environ["LOCALAPPDATA"]) / "hermes"
SVC = HOME / "dashboard-service"
VBS = SVC / "Hermes_Dashboard_Tailscale.vbs"
GUARD = SVC / "rtb_dashboard_guard.py"
PY = HOME / "hermes-agent" / "venv" / "Scripts" / "python.exe"
SRC_GUARD = Path(__file__).with_name("dashboard_guard.py")

WAIT_START = "ipReady = False"
WAIT_END = "If Not ipReady Then WScript.Quit 2"
GUARD_BLOCK = (
    "' RTB F2 batch 2: refuse to start without an HTTPS non-loopback public URL\r\n"
    f"guard = \"\"\"{PY}\"\" \"\"{GUARD}\"\"\"\r\n"
    "rc = sh.Run(guard, 0, True)\r\n"
    "If rc <> 0 Then WScript.Quit rc"
)


def sha(p):
    return hashlib.sha256(Path(p).read_bytes()).hexdigest()


def atomic_write(path, data):
    tmp = path.with_name(path.name + ".rtb-tmp")
    tmp.write_bytes(data)
    os.replace(tmp, path)


def edited(text):
    a, b = text.find(WAIT_START), text.find(WAIT_END)
    if a < 0 or b < a or text.count(WAIT_START) != 1 or text.count(WAIT_END) != 1:
        raise RuntimeError("Tailscale-IP wait block not found exactly once")
    out = text[:a] + GUARD_BLOCK + text[b + len(WAIT_END):]
    out = out.replace("Dim sh, env, cmd, rc, i, ex, ipReady, output", "Dim sh, env, cmd, rc, guard", 1)
    if "Dim sh, env, cmd, rc, guard" not in out or "--host 127.0.0.1 --port 9120" not in out:
        raise RuntimeError("unexpected launcher layout")
    return out


def guard_dry_run():
    env = dict(os.environ, HERMES_HOME=str(HOME), PYTHONPATH=str(HOME / "hermes-agent"), PYTHONIOENCODING="utf-8")
    code = ("import runpy,sys; g=runpy.run_path(sys.argv[1]); import os; "
            "print(g['evaluate'](g['_resolve'](), os.environ)[1])")
    r = subprocess.run([str(PY), "-c", code, str(GUARD)], capture_output=True, text=True, env=env, cwd=str(HOME))
    return r.stdout.strip().splitlines()[-1] if r.stdout.strip() else "error"


def rollback(bdir):
    meta = json.loads((bdir / "dashboard-service" / "VBS_SHA256.json").read_text(encoding="utf-8"))
    original = (bdir / "dashboard-service" / VBS.name).read_bytes()
    if hashlib.sha256(original).hexdigest() != meta["sha256"]:
        print("ROLLBACK FAILED: backup mismatch"); return 4
    expected = edited(original.decode("utf-8")).encode("utf-8")
    if VBS.read_bytes() not in (original, expected):
        print("ROLLBACK FAILED: launcher changed"); return 4
    atomic_write(VBS, original)
    if GUARD.exists():
        GUARD.unlink()
    ok = sha(VBS) == meta["sha256"] and not GUARD.exists()
    print("ROLLBACK", "ok" if ok else "FAILED")
    return 0 if ok else 4


def valid_backup(bdir):
    try:
        meta = json.loads((bdir / "META.json").read_text(encoding="utf-8"))
        label = meta["label"]
        return (isinstance(label, str) and bool(label) and
                bdir.name.startswith(f"hermes-{label}-") and
                (bdir / "SHA256SUMS.json").is_file())
    except (OSError, ValueError, KeyError, TypeError):
        return False


def main():
    bdir = Path(sys.argv[1])
    if not valid_backup(bdir):
        print("ABORT: not a Hermes backup directory"); return 2
    if len(sys.argv) > 2 and sys.argv[2] == "--rollback":
        return rollback(bdir)
    if (bdir / "dashboard-service").exists():
        print("ABORT: dashboard-service backup already exists"); return 2
    text = VBS.read_bytes().decode("utf-8")
    if "rtb_dashboard_guard.py" in text:
        print("ABORT: guard already installed; nothing changed"); return 3
    new = edited(text)  # validate before touching anything
    (bdir / "dashboard-service").mkdir(exist_ok=True)
    shutil.copy2(VBS, bdir / "dashboard-service" / VBS.name)
    (bdir / "dashboard-service" / "VBS_SHA256.json").write_text(json.dumps({"sha256": sha(VBS)}), encoding="utf-8")
    if sha(bdir / "dashboard-service" / VBS.name) != sha(VBS):
        print("ABORT: launcher backup mismatch; nothing changed"); return 2
    try:
        shutil.copy2(SRC_GUARD, GUARD)
        atomic_write(VBS, new.encode("utf-8"))
        checks = {
            "guard_installed": sha(GUARD) == sha(SRC_GUARD),
            "vbs_has_guard": "rtb_dashboard_guard.py" in VBS.read_text(encoding="utf-8"),
            "vbs_no_ip_wait": "ipReady" not in VBS.read_text(encoding="utf-8"),
            "vbs_dashboard_cmd_unchanged": "--host 127.0.0.1 --port 9120 --no-open" in VBS.read_text(encoding="utf-8"),
            "guard_dry_run_ok": guard_dry_run() == "ok",
        }
        print("CHECKS", json.dumps(checks))
        if not all(checks.values()):
            raise RuntimeError("verification failed")
    except BaseException as exc:
        print("ROLLBACK:", type(exc).__name__)
        rollback(bdir)
        return 1
    print("F2 BATCH 2 GUARD OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
