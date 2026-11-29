import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import f6_install_policy as f6  # noqa: E402

try:
    import yaml
except ImportError:  # pragma: no cover
    yaml = None

DEFAULT = "model: x\nkanban:\n  enabled: true\n  timeout: 30\nplugins:\n  enabled:\n    - orca-status\n    - rtb_memory_bridge\nother: 1\n"
EMPTY = "a: 1\r\nplugins:\r\n  enabled: []\r\nb: 2\r\n"
TRADING = "a: 1\r\nplugins:\r\n  enabled:\r\n    - rtb-paper-commands\r\nb: 2\r\n"


@unittest.skipIf(yaml is None, "PyYAML required")
class F6InstallTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        r = Path(self.tmp.name)
        self.root, self.engram, self.backup = r / "hermes", r / "engram", r / "bk"
        self.backup.mkdir()
        (self.backup / 'META.json').write_text('{}')
        (self.root / "plugins").mkdir(parents=True)
        (self.root / "config.yaml").write_bytes(DEFAULT.encode())
        for n in f6.MAP:
            if n == "default":
                continue
            d = self.root / "profiles" / n
            d.mkdir(parents=True)
            (d / "config.yaml").write_bytes((TRADING if n == "rtbtrading" else EMPTY).encode())
        self.originals = {n: (f6.profile_home(self.root, n) / "config.yaml").read_bytes() for n in f6.MAP}
        self.key = lambda home: "key:" + Path(home).name

    def tearDown(self):
        self.tmp.cleanup()

    def run_apply(self):
        f6.apply(self.root, self.engram, self.backup, self.key, yaml, log=lambda *_: None)

    def cfg(self, n):
        return (f6.profile_home(self.root, n) / "config.yaml").read_bytes()

    def test_apply_installs_plugin_policy_and_configs(self):
        self.run_apply()
        # Hermes loads runtime plugins from each profile's own home/plugins.
        for n in f6.MAP:
            plug = f6.profile_home(self.root, n) / "plugins" / f6.PLUGIN
            self.assertTrue((plug / "__init__.py").exists(), n)
            self.assertFalse((plug / "tests").exists(), n)
        pol = json.loads((self.engram / "orchestration.json").read_text())
        self.assertEqual(set(pol["profiles"]), set(f6.MAP))
        self.assertEqual(pol["profiles"]["rtb-orquestador"]["delegates_to"], ["rtb-worker", "rtb-revisor", "rtbanalysis"])
        self.assertEqual(pol["profiles"]["rtbtrading"]["max_active"], 1)
        self.assertEqual(pol["global_max_active"], 8)
        self.assertNotIn("max_hops", pol)
        d = yaml.safe_load(self.cfg("default"))
        self.assertEqual(d["plugins"]["enabled"], ["orca-status", "rtb_memory_bridge", f6.PLUGIN])
        self.assertEqual(d["kanban"]["max_in_progress_per_profile"], 4)
        self.assertEqual(d["other"], 1)
        t = self.cfg("rtbtrading")
        self.assertEqual(yaml.safe_load(t)["plugins"]["enabled"], ["rtb-paper-commands", f6.PLUGIN])
        self.assertNotIn(b"\n", t.replace(b"\r\n", b""))  # CRLF kept
        self.assertEqual(yaml.safe_load(self.cfg("rtb-worker"))["plugins"]["enabled"], [f6.PLUGIN])

    def test_apply_is_idempotent_and_keeps_true_originals(self):
        self.run_apply()
        first = {n: self.cfg(n) for n in f6.MAP}
        self.run_apply()
        self.assertEqual({n: self.cfg(n) for n in f6.MAP}, first)
        for n in f6.MAP:
            self.assertEqual((self.backup / "f6-configs" / f"{n}.yaml").read_bytes(), self.originals[n])

    def test_rollback_restores_byte_identical_and_removes_plugin(self):
        self.run_apply()
        f6.rollback(self.root, self.backup, log=lambda *_: None)
        for n in f6.MAP:
            self.assertEqual(self.cfg(n), self.originals[n])
        for n in f6.MAP:
            self.assertFalse((f6.profile_home(self.root, n) / "plugins" / f6.PLUGIN).exists(), n)
        self.assertTrue((self.engram / "orchestration.json").exists())

    def test_apply_requires_backup_and_writes_nothing_without_it(self):
        with self.assertRaises(SystemExit):
            f6.apply(self.root, self.engram, self.backup / "missing", self.key, yaml, log=lambda *_: None)
        self.assertFalse((self.root / "plugins" / f6.PLUGIN).exists())
        self.assertFalse(self.engram.exists())
        self.assertEqual({n: self.cfg(n) for n in f6.MAP}, self.originals)

    def test_empty_home_key_fails_closed(self):
        with self.assertRaises(SystemExit):
            f6.apply(self.root, self.engram, self.backup, lambda h: "", yaml, log=lambda *_: None)
        self.assertEqual({n: self.cfg(n) for n in f6.MAP}, self.originals)

    def test_unsupported_plugins_shape_is_refused(self):
        with self.assertRaises(SystemExit):
            f6.edit_config("plugins:\n  disabled: []\n", False)

    def test_flow_list_comment_and_existing_kanban_value(self):
        text = "plugins:\n  # managed\n  disabled: []\n  enabled: [orca-status]\nkanban:\n  max_in_progress_per_profile: 16\n  timeout: 3\n"
        out = f6.edit_config(text, True)
        d = yaml.safe_load(out)
        self.assertEqual(d["plugins"]["enabled"], ["orca-status", f6.PLUGIN])
        self.assertEqual(d["plugins"]["disabled"], [])
        self.assertEqual(d["kanban"], {"max_in_progress_per_profile": 4, "timeout": 3})
        self.assertIn("# managed", out)
        f6.check_edit(text, out, True, yaml)
        self.assertEqual(f6.edit_config(out, True), out)

    def test_backup_without_meta_is_refused_before_any_write(self):
        (self.backup / 'META.json').unlink()
        with self.assertRaises(SystemExit):
            self.run_apply()
        self.assertFalse((self.root / "plugins" / f6.PLUGIN).exists())
        self.assertEqual({n: self.cfg(n) for n in f6.MAP}, self.originals)

    def test_broad_acl_backup_is_refused(self):
        with self.assertRaises(SystemExit):
            f6.apply(self.root, self.engram, self.backup, self.key, yaml, log=lambda *_: None, acl_check=lambda p: False)
        self.assertEqual({n: self.cfg(n) for n in f6.MAP}, self.originals)

    def test_new_profile_is_synced_default_deny_and_owner_policy_kept(self):
        self.run_apply()
        pj = self.engram / "orchestration.json"
        pol = json.loads(pj.read_text())
        pol["profiles"]["rtb-worker"]["max_active"] = 0  # owner tightened it
        pj.write_text(json.dumps(pol))
        d = self.root / "profiles" / "newbot"
        d.mkdir()
        (d / "config.yaml").write_bytes(EMPTY.encode())
        self.run_apply()
        pol = json.loads(pj.read_text())
        self.assertEqual(pol["profiles"]["rtb-worker"]["max_active"], 0)
        self.assertEqual(pol["profiles"]["newbot"]["delegates_to"], [])
        self.assertTrue((d / "plugins" / f6.PLUGIN / "__init__.py").exists())
        self.assertIn(f6.PLUGIN, yaml.safe_load((d / "config.yaml").read_bytes())["plugins"]["enabled"])
        self.assertTrue((self.backup / "orchestration.json.before").exists())

    def test_one_unsupported_config_writes_nothing(self):
        bad = self.root / "profiles" / "rtbtrading" / "config.yaml"
        bad.write_bytes(b"a: 1\nplugins:\n  disabled: []\n")
        with self.assertRaises(SystemExit):
            self.run_apply()
        self.assertFalse((self.root / "plugins" / f6.PLUGIN).exists())
        self.assertFalse((self.engram / "orchestration.json").exists())
        self.assertEqual(self.cfg("default"), self.originals["default"])

    def test_rollback_keeps_later_unrelated_edits(self):
        self.run_apply()
        cfg = self.root / "config.yaml"
        cfg.write_bytes(cfg.read_bytes() + b"later: edit\n")
        f6.rollback(self.root, self.backup, log=lambda *_: None)
        d = yaml.safe_load(cfg.read_bytes())
        self.assertEqual(d["later"], "edit")
        self.assertNotIn(f6.PLUGIN, d["plugins"]["enabled"])
        self.assertNotIn("max_in_progress_per_profile", d["kanban"])
        self.assertTrue((self.backup / "f6-prerollback" / "default.yaml").exists())

if __name__ == "__main__":
    unittest.main()
