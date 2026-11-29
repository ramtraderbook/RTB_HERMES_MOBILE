import copy
import os
import unittest
from config import load, ConfigError, default_config_path

def sample():
    return {"profiles": {"a": {"home_key": "ha", "delegates_to": ["b"], "max_active": 1}, "b": {"home_key": "hb", "delegates_to": [], "max_active": 2}}, "global_max_active": 3}

class ConfigTests(unittest.TestCase):
    def test_valid(self):
        self.assertEqual(load(sample()).global_max_active, 3)

    def test_invalid(self):
        for path, value in [(("extra",), 1), (("global_max_active",), -1), (("global_max_active",), True), (("max_hops",), 0), (("max_hops",), 4), (("profiles",), {}), (("profiles","a","home_key"), ""), (("profiles","a","delegates_to"), [1]), (("profiles","a","max_active"), -1), (("profiles","a","extra"), 1)]:
            raw = sample()
            node = raw
            for key in path[:-1]: node = node[key]
            node[path[-1]] = value
            with self.subTest(path=path), self.assertRaises(ConfigError): load(raw)

    def test_paths(self):
        base = os.path.abspath("policy-root")
        self.assertEqual(str(default_config_path({"RTB_ORCH_POLICY_CONFIG": base})), base)
        self.assertEqual(str(default_config_path({"LOCALAPPDATA": base})), os.path.join(base, "rtb-engram", "orchestration.json"))
        for env in ({}, {"LOCALAPPDATA": "relative"}, {"RTB_ORCH_POLICY_CONFIG": "relative"}):
            with self.assertRaises(ConfigError): default_config_path(env)
