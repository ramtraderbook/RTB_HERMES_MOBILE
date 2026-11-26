import unittest
from config import load
from policy import Policy, resolve_target
from tests.test_config import sample

class PolicyTests(unittest.TestCase):
    def test_decisions(self):
        raw = sample()
        policy = Policy(load(raw))
        self.assertTrue(policy.authorize("a", "b", {}, 0).allowed)
        for caller, target, counts, total, reason in [("b","a",{},0,"not authorized to delegate to a"), ("missing","b",{},0,None), ("a","missing",{},0,None), ("a","a",{},0,None), ("a","b",{"b":2},0,"quota"), ("a","b",{},3,"quota")]:
            with self.subTest(caller=caller,target=target,counts=counts,total=total):
                decision = policy.authorize(caller,target,counts,total)
                self.assertFalse(decision.allowed)
                if reason: self.assertEqual(decision.reason, reason)
        raw["profiles"]["b"]["delegates_to"] = ["*"]
        self.assertTrue(Policy(load(raw)).authorize("b","a",{},0).allowed)

    def test_resolution(self):
        known = ["Alpha", "Beta"]
        self.assertEqual(resolve_target("ALPHA", known, {}), "Alpha")
        self.assertEqual(resolve_target("@helper", known, {"helper": "Beta"}), "Beta")
        self.assertIsNone(resolve_target("@missing", known, {}))
        self.assertIsNone(resolve_target("alpha", ["Alpha", "ALPHA"], {}))
        self.assertIsNone(resolve_target("@helper", known, {"helper": "missing"}))
