"""Tests for the §19 Hermes backup (fake HERMES_HOME only).

Run: python -m unittest tool/rtb/test_hermes_backup.py
"""
import json
import sqlite3
import tempfile
import unittest
from pathlib import Path

import hermes_backup as hb


def make_home(root):
    home = root / "hermes"
    (home / "memories").mkdir(parents=True)
    (home / "memories" / "MEMORY.md").write_text("m", encoding="utf-8")
    (home / "config.yaml").write_text("a: 1\n", encoding="utf-8")
    (home / "auth.json").write_text("{}", encoding="utf-8")  # outside the scope
    (home / "memories" / "token.txt").write_text("x", encoding="utf-8")  # in scope, excluded
    prof = home / "profiles" / "p1"
    (prof / "sessions").mkdir(parents=True)
    (prof / "sessions" / "s.json").write_text("{}", encoding="utf-8")
    con = sqlite3.connect(prof / "state.db")
    con.execute("PRAGMA journal_mode=WAL")
    con.execute("create table t(x)")
    con.execute("insert into t values (1)")
    con.commit()  # left open: WAL and SHM exist, like a live DB
    return home, con


class BackupTest(unittest.TestCase):
    def test_backup_and_drill(self):
        with tempfile.TemporaryDirectory() as tmp:
            home, con = make_home(Path(tmp))
            before = {p: hb.sha(p) for p in home.rglob("*") if p.is_file() and p.suffix != ".db-shm"}
            rc = hb.main(["t", "--home", str(home), "--dest", str(Path(tmp) / "bk")])
            after = {p: hb.sha(p) for p in before if p.exists()}
            con.close()  # closing checkpoints the WAL; compare before it
            self.assertEqual(rc, 0)
            bdir = next((Path(tmp) / "bk").glob("hermes-t-*"))
            manifest = json.loads((bdir / "SHA256SUMS.json").read_text(encoding="utf-8"))
            self.assertIn("config.yaml", manifest)
            self.assertIn("memories/MEMORY.md", manifest)
            self.assertIn("profiles/p1/sessions/s.json", manifest)
            self.assertIn("profiles/p1/state.db", manifest)
            self.assertNotIn("auth.json", manifest)
            self.assertNotIn("memories/token.txt", manifest)
            self.assertFalse(any(k.endswith(("-wal", "-shm")) for k in manifest))
            copy = sqlite3.connect(bdir / "profiles/p1/state.db")
            self.assertEqual(copy.execute("select x from t").fetchall(), [(1,)])
            copy.close()
            meta = json.loads((bdir / "META.json").read_text(encoding="utf-8"))
            self.assertEqual(meta["excluded_credential_files"], 1)
            self.assertIn("retention", meta)
            for p, h in before.items():
                if not p.name.endswith(("-wal", "-shm")):
                    self.assertEqual(after[p], h, f"live file changed: {p.name}")

    def test_drill_detects_tampering(self):
        with tempfile.TemporaryDirectory() as tmp:
            home, con = make_home(Path(tmp))
            bdir, manifest, dbs, _ = hb.backup(home, Path(tmp) / "bk", "t")
            con.close()
            (bdir / "config.yaml").write_text("tampered", encoding="utf-8")
            bad_hash, bad_db = hb.restore_drill(bdir, manifest, dbs)
            self.assertEqual(bad_hash, ["config.yaml"])
            self.assertEqual(bad_db, [])


class OwnerOnlyAclTest(unittest.TestCase):
    @unittest.skipUnless(__import__("os").name == "nt", "Windows DACL")
    def test_drops_explicit_grants_to_others(self):
        import subprocess
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp) / "with space" / "bk"  # JD-C-006 regression: spaces
            d.parent.mkdir()
            d.mkdir()
            subprocess.run(["icacls", str(d), "/grant", "*S-1-1-0:(OI)(CI)R"], capture_output=True, check=True)
            hb.protect_owner_only(d)
            out = subprocess.run(["icacls", str(d)], capture_output=True, text=True).stdout
            self.assertNotIn("Everyone", out)
            self.assertNotIn("(I)", out)


if __name__ == "__main__":
    unittest.main()
