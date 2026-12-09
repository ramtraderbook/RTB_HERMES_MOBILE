"""Tests for the §19 Hermes backup (fake HERMES_HOME only).

Run: python -m unittest tool/rtb/test_hermes_backup.py
"""
import json
import shutil
import sqlite3
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import hermes_backup as hb


def make_home(root):
    home = root / "hermes"
    (home / "memories").mkdir(parents=True)
    (home / "memories" / "MEMORY.md").write_text("m", encoding="utf-8")
    (home / "config.yaml").write_text("a: 1\n", encoding="utf-8")
    (home / "auth.json").write_text("{}", encoding="utf-8")
    (home / ".env").write_text("TOKEN=credential-secret-value\n", encoding="utf-8")
    (home / "memories" / "token.txt").write_text("credential-secret-value", encoding="utf-8")  # in scope, excluded
    prof = home / "profiles" / "p1"
    (prof / "sessions").mkdir(parents=True)
    (prof / "sessions" / "s.json").write_text("{}", encoding="utf-8")
    (prof / "auth.json").write_text("{}", encoding="utf-8")
    con = sqlite3.connect(prof / "state.db")
    con.execute("PRAGMA journal_mode=WAL")
    con.execute("create table t(x)")
    con.execute("insert into t values (1)")
    con.commit()  # left open: WAL and SHM exist, like a live DB
    return home, con


class BackupTest(unittest.TestCase):
    def setUp(self):
        env = patch.dict("os.environ", {"LOCALAPPDATA": ""})
        env.start()
        self.addCleanup(env.stop)

    def test_explicit_restore_drill_and_manifest(self):
        import contextlib
        import io
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            home, con = make_home(root)
            try:
                bdir, _, _, _ = hb.backup(home, root / "bk", "drill")
                manifest = json.loads((bdir / "LIVE_SOURCE_MANIFEST.json").read_text(encoding="utf-8"))
                self.assertEqual(manifest["config.yaml"], {"size": (home / "config.yaml").stat().st_size, "sha256": hb.sha(home / "config.yaml")})
                self.assertEqual(manifest["profiles/p1/state.db"]["sha256"], hb.sha(bdir / "profiles/p1/state.db"))
                target = root / "restored"
                out = io.StringIO()
                with contextlib.redirect_stdout(out):
                    rc = hb.main(["--home", str(home), "--restore-drill", str(bdir), str(target)])
                self.assertEqual(rc, 0)
                self.assertEqual(json.loads(out.getvalue())["status"], "PASS")
                self.assertEqual((target / "config.yaml").read_bytes(), (home / "config.yaml").read_bytes())
                (bdir / "config.yaml").write_text("tampered", encoding="utf-8")
                out = io.StringIO()
                with contextlib.redirect_stdout(out):
                    rc = hb.main(["--home", str(home), "--restore-drill", str(bdir), str(root / "bad")])
                self.assertEqual(rc, 1)
                self.assertEqual(json.loads(out.getvalue())["status"], "FAIL")
                for forbidden in (home, root, home / "new"):
                    out = io.StringIO()
                    with contextlib.redirect_stdout(out):
                        rc = hb.main(["--home", str(home), "--restore-drill", str(bdir), str(forbidden)])
                    self.assertEqual(rc, 1)
                    self.assertEqual(json.loads(out.getvalue())["status"], "FAIL")
                self.assertFalse((home / "new").exists())
                nonempty = root / "nonempty"
                nonempty.mkdir()
                (nonempty / "keep").write_text("unchanged")
                default_home = root / "local" / "hermes"
                default_home.mkdir(parents=True)
                with patch.dict("os.environ", {"LOCALAPPDATA": str(root / "local")}):
                    for forbidden in (nonempty, default_home, default_home.parent):
                        with contextlib.redirect_stdout(io.StringIO()):
                            rc = hb.main(["--home", str(home), "--restore-drill", str(bdir), str(forbidden)])
                        self.assertEqual(rc, 1)
                self.assertEqual((nonempty / "keep").read_text(), "unchanged")
            finally:
                con.close()

    def test_candidate_rejects_symlink_escape(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            home = root / "home"
            (home / "sessions").mkdir(parents=True)
            outside = root / "outside"
            outside.write_text("private")
            link = home / "sessions" / "safe.txt"
            try:
                link.symlink_to(outside)
            except OSError:
                self.skipTest("symlinks unavailable")
            self.assertFalse(hb.safe_candidate(link, home))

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
            self.assertEqual(meta["excluded_credential_files"], [
                ".env", "auth.json", "memories/token.txt", "profiles/p1/auth.json"])
            self.assertFalse((bdir / "auth.json").exists())
            self.assertFalse((bdir / ".env").exists())
            self.assertFalse((bdir / "profiles" / "p1" / "auth.json").exists())
            self.assertTrue(meta["credentials_not_included"])
            self.assertIn("-wal/-shm", meta["sqlite_source_sidecars"])
            self.assertNotIn("credential-secret-value", json.dumps(meta))
            self.assertIn("retention", meta)
            for p, h in before.items():
                if not p.name.endswith(("-wal", "-shm")):
                    self.assertEqual(after[p], h, f"live file changed: {p.name}")

    def test_extra_wal_and_credentials(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            home, home_con = make_home(root)
            extra = root / "extra-source"
            extra.mkdir()
            (extra / "private.token").write_text("secret", encoding="utf-8")
            con = sqlite3.connect(extra / "data.db")
            con.execute("PRAGMA journal_mode=WAL")
            con.execute("create table t(x)")
            con.execute("insert into t values (42)")
            con.commit()
            try:
                with patch.dict("os.environ", {"LOCALAPPDATA": str(root)}):
                    rc = hb.main(["extra", "--home", str(home), "--dest", str(root / "bk"),
                                  "--extra", "data=" + str(extra)])
                self.assertEqual(rc, 0)
                bdir = next((root / "bk").glob("hermes-extra-*"))
                manifest = json.loads((bdir / "SHA256SUMS.json").read_text(encoding="utf-8"))
                meta = json.loads((bdir / "META.json").read_text(encoding="utf-8"))
                self.assertIn("extra/data/data.db", manifest)
                self.assertIn("extra/data/private.token", meta["excluded_credential_files"])
                self.assertFalse((bdir / "extra/data/private.token").exists())
                copy = sqlite3.connect(bdir / "extra/data/data.db")
                try:
                    self.assertEqual(copy.execute("select x from t").fetchall(), [(42,)])
                finally:
                    copy.close()
                self.assertEqual(hb.restore_drill(bdir, manifest, ["extra/data/data.db"]), ([], []))
            finally:
                con.close()
                home_con.close()

    def test_default_and_repeatable_extras(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            home, con = make_home(root)
            try:
                for name in ("rtb-engram", "one", "two"):
                    (root / name).mkdir()
                    (root / name / "data.txt").write_text(name, encoding="utf-8")
                with patch.dict("os.environ", {"LOCALAPPDATA": str(root)}):
                    rc = hb.main(["multiple", "--home", str(home), "--dest", str(root / "bk"),
                                  "--extra", "first=" + str(root / "one"),
                                  "--extra", "second=" + str(root / "two")])
                self.assertEqual(rc, 0)
                bdir = next((root / "bk").glob("hermes-multiple-*"))
                manifest = json.loads((bdir / "SHA256SUMS.json").read_text(encoding="utf-8"))
                for name in ("rtb-engram", "first", "second"):
                    self.assertIn("extra/" + name + "/data.txt", manifest)
            finally:
                con.close()

    def test_retention_after_success_and_failed_drill(self):
        import contextlib
        import io
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            home, con = make_home(root)
            dest = root / "bk"
            try:
                old = []
                for index in range(3):
                    bdir, _, _, _ = hb.backup(home, dest, str(index))
                    meta_path = bdir / "META.json"
                    meta = json.loads(meta_path.read_text(encoding="utf-8"))
                    meta["utc"] = f"2000010{index + 1}T000000Z"
                    meta_path.write_text(json.dumps(meta), encoding="utf-8")
                    old.append(bdir)
                foreign = dest / "foreign"
                foreign.mkdir()
                missing = dest / "hermes-missing"
                missing.mkdir()
                output = io.StringIO()
                with contextlib.redirect_stdout(output):
                    rc = hb.main(["new", "--home", str(home), "--dest", str(dest), "--keep", "2"])
                self.assertEqual(rc, 0)
                self.assertEqual(json.loads(output.getvalue())["deleted"], [old[0].name, old[1].name])
                self.assertFalse(old[0].exists())
                self.assertFalse(old[1].exists())
                self.assertTrue(old[2].exists())
                self.assertTrue(foreign.exists())
                self.assertTrue(missing.exists())
                with patch.object(hb, "restore_drill", return_value=(["bad"], [])):
                    rc = hb.main(["failed", "--home", str(home), "--dest", str(dest), "--keep", "1"])
                self.assertEqual(rc, 1)
                self.assertTrue(old[2].exists())
                self.assertTrue(next(dest.glob("hermes-new-*")).exists())
            finally:
                con.close()

    def test_retention_never_prunes_a_backup_holding_a_rollback_payload(self):
        import contextlib
        import io
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            home, con = make_home(root)
            dest = root / "bk"
            try:
                kept = []
                for index in range(2):
                    bdir, _, _, _ = hb.backup(home, dest, str(index))
                    meta_path = bdir / "META.json"
                    meta = json.loads(meta_path.read_text(encoding="utf-8"))
                    meta["utc"] = f"2000010{index + 1}T000000Z"
                    meta_path.write_text(json.dumps(meta), encoding="utf-8")
                    kept.append(bdir)
                (kept[0] / "f6-configs").mkdir()
                (kept[0] / "f6-configs" / "default.yaml").write_text("x")
                with contextlib.redirect_stdout(io.StringIO()):
                    rc = hb.main(["new", "--home", str(home), "--dest", str(dest), "--keep", "1"])
                self.assertEqual(rc, 0)
                self.assertTrue(kept[0].exists())   # holds f6-configs
                self.assertFalse(kept[1].exists())  # plain backup, pruned
            finally:
                con.close()

    def test_tool_version_recorded(self):
        with tempfile.TemporaryDirectory() as tmp:
            home, con = make_home(Path(tmp))
            try:
                bdir, _, _, _ = hb.backup(home, Path(tmp) / "bk", "version")
                meta = json.loads((bdir / "META.json").read_text(encoding="utf-8"))
                import subprocess
                expected = subprocess.run(
                    ["git", "-C", str(Path(hb.__file__).resolve().parents[2]),
                     "rev-parse", "--short", "HEAD"],
                    capture_output=True, text=True, check=True).stdout.strip()
                self.assertEqual(meta["tool_version"], expected)
                self.assertEqual(meta["hermes_commit"], "unknown")
                self.assertTrue(meta["utc"].endswith("Z"))
            finally:
                con.close()

    def test_drill_detects_tampering(self):
        with tempfile.TemporaryDirectory() as tmp:
            home, con = make_home(Path(tmp))
            bdir, manifest, dbs, _ = hb.backup(home, Path(tmp) / "bk", "t")
            con.close()
            (bdir / "config.yaml").write_text("tampered", encoding="utf-8")
            bad_hash, bad_db = hb.restore_drill(bdir, manifest, dbs)
            self.assertEqual(bad_hash, ["config.yaml"])
            self.assertEqual(bad_db, [])

    def test_missing_config_fails_before_backup(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp) / "h"
            home.mkdir()
            dest = Path(tmp) / "bk"
            rc = hb.main(["t", "--home", str(home), "--dest", str(dest)])
            self.assertEqual(rc, 1)
            self.assertFalse(list(dest.glob("hermes-*")))

    def test_empty_manifest_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp) / "h"
            home.mkdir()
            (home / "config.yaml").write_text("a: 1\n", encoding="utf-8")
            dest = Path(tmp) / "bk"
            with patch.object(hb, "candidates", lambda _home: []):
                with self.assertRaises(RuntimeError) as caught:
                    hb.backup(home, dest, "t")
            self.assertIn("empty", str(caught.exception))
            self.assertFalse(list(dest.glob("hermes-*")))

    def test_drill_tree_is_removed(self):
        with tempfile.TemporaryDirectory() as tmp:
            home, con = make_home(Path(tmp))
            bdir, manifest, dbs, _ = hb.backup(home, Path(tmp) / "bk", "t")
            con.close()
            drill = Path(tmp) / "drill-ok"

            def fake_mkdtemp(prefix=""):
                drill.mkdir()
                return str(drill)

            with patch.object(hb.tempfile, "mkdtemp", fake_mkdtemp):
                bad_hash, bad_db = hb.restore_drill(bdir, manifest, dbs)
            self.assertEqual(bad_hash, [])
            self.assertEqual(bad_db, [])
            self.assertFalse(drill.exists())

    def test_drill_left_behind_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            home, con = make_home(Path(tmp))
            bdir, manifest, dbs, _ = hb.backup(home, Path(tmp) / "bk", "t")
            con.close()
            drill = Path(tmp) / "drill-left"
            drill.mkdir()
            with patch.object(hb.tempfile, "mkdtemp", return_value=str(drill)):
                with patch.object(hb.shutil, "rmtree", lambda *_a, **_k: None):
                    with self.assertRaises(RuntimeError) as caught:
                        hb.restore_drill(bdir, manifest, dbs)
            self.assertIn("not removed", str(caught.exception))
            shutil.rmtree(drill)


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
