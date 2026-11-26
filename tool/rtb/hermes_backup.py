"""Consistent Hermes backup with an off-path restore drill (spec §19.2).

Usage: python tool/rtb/hermes_backup.py <label> [--home DIR] [--dest DIR] [--extra NAME=PATH ...] [--keep N]

Copies, for HERMES_HOME and every profile: config.yaml, SOUL.md, the
memories/, sessions/, cron/ and kanban/ trees and every SQLite database.
SQLite files are copied with the online backup API from a read-only
connection so a live WAL is included. That open can create -wal/-shm beside
the source; those sidecars are not copied (META.json records this). Credential
files are excluded by name. Each root is also scanned for credential-like
names (auth.json, .env, and the same patterns). Those names are listed and
never opened or copied. Relative paths go in META.json and
credentials_not_included is set, so the owner knows what to back up separately.

Writes SHA256SUMS.json and META.json (Hermes commit, UTC time, retention),
makes the backup root owner-only before any copy, then restores the backup
into a temporary directory, re-hashes every file and runs
PRAGMA integrity_check on every database copy. The drill directory is removed
afterwards; the backup fails if it is still there. Exit 0 only when the home
has config.yaml, the manifest is non-empty, and the drill passes.
Never prints file contents.
"""
import argparse
import datetime
import hashlib
import json
import os
import re
import shutil
import sqlite3
import subprocess
import sys
import tempfile
from pathlib import Path

TREES = ("memories", "sessions", "cron", "kanban")
FILES = ("config.yaml", "SOUL.md")
SKIP_SUFFIX = re.compile(r"(-wal|-shm|-journal|\.lock)$", re.I)
SENSITIVE = re.compile(r"(auth|secret|token|credential|password|apikey|api_key|\.env$|\.pem$|\.key$|\.p12$|\.pfx$)", re.I)
RETENTION = "older hermes-* backups are removed after a successful restore drill"


def sha(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def is_sqlite(path):
    with open(path, "rb") as f:
        return f.read(16) == b"SQLite format 3\x00"


def roots(home):
    yield home
    profiles = home / "profiles"
    if profiles.is_dir():
        yield from sorted(p for p in profiles.iterdir() if p.is_dir())


def root_credential_rels(home):
    """Credential-like file names in each root. The files are not opened."""
    rels = []
    for root in roots(home):
        try:
            entries = list(os.scandir(root))
        except OSError:
            continue
        for entry in entries:
            try:
                listed = entry.is_file(follow_symlinks=False) or entry.is_symlink()
            except OSError:
                continue
            if listed and SENSITIVE.search(entry.name):
                rels.append((root / entry.name).relative_to(home).as_posix())
    return rels


def safe_candidate(path, home):
    try:
        for part in (path, *path.relative_to(home).parents):
            current = part if part == path else home / part
            st = current.lstat()
            if current.is_symlink() or getattr(st, "st_file_attributes", 0) & 0x400:
                return False
        return path.resolve().is_relative_to(home.resolve())
    except (OSError, ValueError):
        return False


def candidates(home):
    for root in roots(home):
        for name in FILES:
            if (root / name).is_file():
                yield root / name
        for db in sorted(root.glob("*.db")):
            if db.is_file():
                yield db
        for tree in TREES:
            if (root / tree).is_dir():
                yield from sorted(p for p in (root / tree).rglob("*") if p.is_file())


def sqlite_copy(src, dst):
    # mode=ro reads a live WAL. SQLite may still create -wal/-shm next to src.
    uri = Path(src).resolve().as_uri() + "?mode=ro"
    s = sqlite3.connect(uri, uri=True)
    try:
        d = sqlite3.connect(dst)
        try:
            s.backup(d)
        finally:
            d.close()
    finally:
        s.close()


OWNER_ONLY_PS = r"""
$p = $env:RTB_ACL_PATH  # via the environment: no re-parsing, spaces are safe
$me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
$acl = New-Object System.Security.AccessControl.DirectorySecurity
$acl.SetAccessRuleProtection($true, $false)
$acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($me, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')))
Set-Acl -LiteralPath $p -AclObject $acl
$r = Get-Acl -LiteralPath $p
$rules = @($r.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier]))
if ($r.AreAccessRulesProtected -and $rules.Count -eq 1 -and $rules[0].IdentityReference -eq $me -and $rules[0].AccessControlType -eq 'Allow') { 'OWNER-ONLY' } else { 'NOT-OWNER-ONLY' }
"""


def protect_owner_only(path):
    """Replace the whole DACL with one owner FullControl rule (explicit grants to
    other principals are dropped) and read it back. Raises unless verified."""
    if os.name != "nt":
        os.chmod(path, 0o700)
        if os.stat(path).st_mode & 0o077:
            raise RuntimeError("backup root is not owner-only")
        return
    env = dict(os.environ, RTB_ACL_PATH=str(path))
    r = subprocess.run(["powershell", "-NoProfile", "-NonInteractive", "-Command", OWNER_ONLY_PS],
                       capture_output=True, text=True, env=env)
    if r.returncode != 0 or r.stdout.strip().splitlines()[-1:] != ["OWNER-ONLY"]:
        raise RuntimeError("backup root ACL could not be made owner-only")


def backup(home, dest_root, label, extras=()):
    if not (home / "config.yaml").is_file():
        raise RuntimeError("home has no config.yaml")
    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    dest_root.mkdir(parents=True, exist_ok=True)
    protect_owner_only(dest_root)
    bdir = dest_root / f"hermes-{label}-{stamp}"
    bdir.mkdir()
    manifest, excluded, dbs = {}, [], []
    seen = set()

    def note(rel):
        if rel not in seen:
            seen.add(rel)
            excluded.append(rel)

    for rel in root_credential_rels(home):
        note(rel)
    for src in candidates(home):
        if not safe_candidate(src, home):
            continue
        rel = src.relative_to(home).as_posix()
        if SENSITIVE.search(src.name):
            note(rel)
            continue
        if SKIP_SUFFIX.search(src.name):
            continue
        dst = bdir / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        if is_sqlite(src):
            sqlite_copy(src, dst)
            dbs.append(rel)
        else:
            shutil.copy2(src, dst)
        manifest[rel] = sha(dst)
    for name, root in extras:
        for src in sorted(root.rglob("*")):
            if src.is_symlink() or not src.is_file():
                continue
            rel = (Path("extra") / name / src.relative_to(root)).as_posix()
            if SENSITIVE.search(src.name):
                note(rel)
                continue
            if SKIP_SUFFIX.search(src.name):
                continue
            dst = bdir / rel
            dst.parent.mkdir(parents=True, exist_ok=True)
            if is_sqlite(src):
                sqlite_copy(src, dst)
                dbs.append(rel)
            else:
                shutil.copy2(src, dst)
            manifest[rel] = sha(dst)
    excluded.sort()
    if not manifest:
        shutil.rmtree(bdir)
        raise RuntimeError("backup manifest is empty")
    commit = subprocess.run(["git", "-C", str(home / "hermes-agent"), "rev-parse", "--short", "HEAD"],
                            capture_output=True, text=True).stdout.strip() or "unknown"
    tool_version = subprocess.run(["git", "-C", str(Path(__file__).resolve().parents[2]),
                                   "rev-parse", "--short", "HEAD"],
                                  capture_output=True, text=True).stdout.strip() or "unknown"
    (bdir / "SHA256SUMS.json").write_text(json.dumps(manifest, indent=1, sort_keys=True), encoding="utf-8")
    (bdir / "META.json").write_text(json.dumps({
        "hermes_commit": commit, "tool_version": tool_version, "utc": stamp, "label": label, "files": len(manifest),
        "sqlite_databases": len(dbs), "excluded_credential_files": excluded,
        "credentials_not_included": True,
        "sqlite_source_sidecars": "opening a source read-only may create -wal/-shm beside it; those files are not copied",
        "retention": RETENTION,
    }, indent=1), encoding="utf-8")
    return bdir, manifest, dbs, excluded


def restore_drill(bdir, manifest, dbs):
    drill = Path(tempfile.mkdtemp(prefix="rtb-restore-drill-"))
    try:
        for rel in manifest:
            dst = drill / rel
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(bdir / rel, dst)
        bad_hash = [rel for rel, h in manifest.items() if sha(drill / rel) != h]
        bad_db = []
        for rel in dbs:
            uri = (drill / rel).resolve().as_uri() + "?mode=ro"
            con = sqlite3.connect(uri, uri=True)
            try:
                if con.execute("PRAGMA integrity_check").fetchone()[0] != "ok":
                    bad_db.append(rel)
            finally:
                con.close()
        return bad_hash, bad_db
    finally:
        try:
            shutil.rmtree(drill)
        except OSError:
            pass
        if drill.exists():
            raise RuntimeError("restore drill tree was not removed")


def prune_backups(dest, current, keep):
    old = []
    for path in dest.glob("hermes-*"):
        if path == current or path.is_symlink() or not path.is_dir():
            continue
        meta_path = path / "META.json"
        sums_path = path / "SHA256SUMS.json"
        if meta_path.is_symlink() or sums_path.is_symlink():
            continue
        try:
            meta = json.loads(meta_path.read_text(encoding="utf-8"))
            sums = json.loads(sums_path.read_text(encoding="utf-8"))
            stamp = meta["utc"]
            if not isinstance(sums, dict) or not sums or not re.fullmatch(r"\d{8}T\d{6}Z", stamp):
                continue
            if not all(key in meta for key in ("hermes_commit", "label", "files", "credentials_not_included")):
                continue
        except (OSError, ValueError, KeyError, TypeError):
            continue
        # A backup that also holds an installer's rollback payload (f6-configs,
        # dashboard-service, plugin-before-*, ...) is never pruned: deleting it
        # would make that rollback impossible.
        own = {"META.json", "SHA256SUMS.json"} | {str(k).replace("\\", "/").split("/")[0] for k in sums}
        if any(entry.name not in own for entry in path.iterdir()):
            continue
        old.append((stamp, path.name, path))
    old.sort()
    deleted = []
    for _, name, path in old[:max(0, len(old) - keep + 1)]:
        shutil.rmtree(path)
        deleted.append(name)
    return deleted


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("label")
    ap.add_argument("--home", default=os.path.join(os.environ.get("LOCALAPPDATA", ""), "hermes"))
    ap.add_argument("--dest", default=os.path.join(os.path.expanduser("~"), ".rtb-backups"))
    ap.add_argument("--extra", action="append", default=[], metavar="NAME=PATH",
                    help="include an additional data root (repeatable)")
    ap.add_argument("--keep", type=int, default=10, help="number of backups to retain (default: 10)")
    a = ap.parse_args(argv)
    if a.keep < 1:
        ap.error("--keep must be at least 1")
    extras = []
    local = os.environ.get("LOCALAPPDATA")
    default_extra = Path(local) / "rtb-engram" if local else None
    if default_extra and default_extra.is_dir():
        extras.append(("rtb-engram", default_extra))
    for item in a.extra:
        name, sep, path = item.partition("=")
        if not sep or not re.fullmatch(r"[A-Za-z0-9_-]+", name) or not path:
            ap.error("--extra must be NAME=PATH with a safe name")
        if any(existing == name for existing, _ in extras):
            ap.error("duplicate extra name: " + name)
        root = Path(path)
        if not root.is_dir():
            ap.error("extra path must be a directory")
        extras.append((name, root))
    home = Path(a.home)
    if not (home / "config.yaml").is_file():
        print(json.dumps({"error": "home has no config.yaml", "credentials_not_included": True}))
        return 1
    try:
        bdir, manifest, dbs, excluded = backup(home, Path(a.dest), a.label, extras)
        bad_hash, bad_db = restore_drill(bdir, manifest, dbs)
    except RuntimeError as exc:
        print(json.dumps({"error": str(exc), "credentials_not_included": True}))
        return 1
    if not manifest:
        print(json.dumps({"error": "backup manifest is empty", "credentials_not_included": True}))
        return 1
    deleted = []
    if not bad_hash and not bad_db:
        deleted = prune_backups(Path(a.dest), bdir, a.keep)
    print(json.dumps({"backup": bdir.name, "files": len(manifest), "sqlite": len(dbs),
                      "deleted": deleted,
                      "excluded_credentials": excluded, "credentials_not_included": True,
                      "drill_hash_mismatch": len(bad_hash),
                      "drill_integrity_failed": len(bad_db)}))
    return 0 if not bad_hash and not bad_db else 1


if __name__ == "__main__":
    sys.exit(main())
