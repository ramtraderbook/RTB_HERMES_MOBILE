import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from config import load, ConfigError

import copy
import unittest


class ConfigTests(unittest.TestCase):
    def setUp(self):
        self.raw = {"store": {"url": "http://127.0.0.1:8123", "token_env": "BRIDGE_TOKEN", "store_id": "instance-1"}, "profiles": {"bot": {"read_domains": ["shared"], "write_domains": [], "publication": "explicit"}}}
        self.env = {"BRIDGE_TOKEN": "secret-token-value"}

    def rejected(self, raw, env=None):
        with self.assertRaises(ConfigError) as caught:
            load(raw, self.env if env is None else env)
        self.assertTrue(str(caught.exception))
        self.assertNotIn("secret-token-value", str(caught.exception))

    def test_valid(self):
        config = load(self.raw, self.env)
        self.assertEqual(config.url, self.raw["store"]["url"])
        self.assertEqual(config.token, self.env["BRIDGE_TOKEN"])
        self.assertEqual(config.store_id, "instance-1")
        self.assertEqual(config.profiles["bot"]["publication"], "explicit")

    def test_home_keys_are_unique_nonempty_strings(self):
        raw = copy.deepcopy(self.raw)
        raw['profiles']['bot']['home_key'] = 'home-a'
        self.assertEqual(load(raw, self.env).profiles['bot']['home_key'], 'home-a')
        for value in ('', '  ', None, 42):
            invalid = copy.deepcopy(raw)
            invalid['profiles']['bot']['home_key'] = value
            self.rejected(invalid)
        raw['profiles']['other'] = copy.deepcopy(raw['profiles']['bot'])
        self.rejected(raw)

    def test_dashboard_users(self):
        self.assertEqual(load(self.raw, self.env).dashboard_users, [])
        raw = copy.deepcopy(self.raw)
        raw['owner'] = {'dashboard_users': ['alice']}
        self.assertEqual(load(raw, self.env).dashboard_users, ['alice'])
        for value in (None, 'alice', [''], ['  '], [1]):
            raw['owner'] = {'dashboard_users': value}
            self.rejected(raw)
        raw['owner'] = {'dashboard_users': [], 'unknown': True}
        self.rejected(raw)

    def test_unknown_keys(self):
        for path in ((), ("store",), ("profiles", "bot")):
            raw = copy.deepcopy(self.raw)
            obj = raw
            for key in path:
                obj = obj[key]
            obj["secret-token-value"] = 1
            with self.subTest(path=path):
                self.rejected(raw)

    def test_store_id_required(self):
        for value in (None, '', '  ', 42):
            raw = copy.deepcopy(self.raw)
            raw['store']['store_id'] = value
            self.rejected(raw)
        raw = copy.deepcopy(self.raw)
        del raw['store']['store_id']
        self.rejected(raw)

    def test_url(self):
        for url in ("http://localhost:8123", "https://127.0.0.1:8123", "http://localhost:7437", "https://127.0.0.1:7437", "http://example.com:8123", "http://localhost.evil:8123", "ftp://localhost:8123", "http://user@localhost:8123", "http://localhost:bad", "http://localhost:0"):
            raw = copy.deepcopy(self.raw)
            raw["store"]["url"] = url
            with self.subTest(url=url):
                self.rejected(raw)

    def test_token(self):
        for name, env in ((None, self.env), ("", self.env), ("MISSING", self.env), ("BRIDGE_TOKEN", {"BRIDGE_TOKEN": ""})):
            raw = copy.deepcopy(self.raw)
            raw["store"]["token_env"] = name
            with self.subTest(name=name):
                self.rejected(raw, env)

    def test_profiles(self):
        for profiles in ({}, [], None):
            raw = copy.deepcopy(self.raw)
            raw["profiles"] = profiles
            self.rejected(raw)

    def test_publication(self):
        for mode in ("auto", None, []):
            raw = copy.deepcopy(self.raw)
            raw["profiles"]["bot"]["publication"] = mode
            self.rejected(raw)

    def test_domains(self):
        for field in ("read_domains", "write_domains"):
            for value in ("shared", [""], [1], None):
                raw = copy.deepcopy(self.raw)
                raw["profiles"]["bot"][field] = value
                self.rejected(raw)


class TokenFileAndDefaultPathTests(unittest.TestCase):
    def raw(self, store):
        return {"store": {"store_id": "instance-1", **store}, "profiles": {"general": {"read_domains": ["*"], "write_domains": [], "publication": "off"}}}

    def test_token_file_is_read(self):
        import tempfile, os
        with tempfile.TemporaryDirectory() as d:
            f = os.path.join(d, "t.token")
            open(f, "w", encoding="utf-8").write("secret-token" + chr(10))
            config = load(self.raw({"url": "http://127.0.0.1:7447", "token_file": f}), {})
            self.assertEqual(config.token, "secret-token")

    def test_missing_token_file_fails_without_echo(self):
        with self.assertRaises(ConfigError) as caught:
            load(self.raw({"url": "http://127.0.0.1:7447", "token_file": "C:/nope/x.token"}), {})
        self.assertNotIn("nope", str(caught.exception))

    def test_exactly_one_token_source(self):
        with self.assertRaises(ConfigError):
            load(self.raw({"url": "http://127.0.0.1:7447"}), {})
        with self.assertRaises(ConfigError):
            load(self.raw({"url": "http://127.0.0.1:7447", "token_env": "X", "token_file": "C:/x"}), {"X": "t"})

    def test_default_config_path(self):
        from config import default_config_path
        from pathlib import Path
        self.assertEqual(default_config_path({"RTB_MEMORY_BRIDGE_CONFIG": "C:/a/b.json"}), Path("C:/a/b.json"))
        self.assertTrue(str(default_config_path({"LOCALAPPDATA": "C:/L"})).endswith("bridge.json"))
        for env in ({}, {'LOCALAPPDATA': 'relative'}, {'RTB_MEMORY_BRIDGE_CONFIG': 'relative'}):
            with self.subTest(env=env), self.assertRaises(ConfigError):
                default_config_path(env)


if __name__ == "__main__":
    unittest.main()
