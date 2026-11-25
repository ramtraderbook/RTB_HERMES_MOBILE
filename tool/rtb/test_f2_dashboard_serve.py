"""Pure-function tests for the F2 batch script (no production calls).

Run: cd tool/rtb && python -m unittest -v
"""
import unittest

import f2_dashboard_serve as f

HOST = "host.example.ts.net"
CFG = 'model: x\ndashboard:\n  public_url: "https://host.example.ts.net"\n  port: 9120\nwebapp:\n  public_url: "https://other"\n'


class ConfigRollbackTest(unittest.TestCase):
    def test_removes_only_the_batch_line(self):
        new, removed = f.config_without_public_url(CFG, HOST)
        self.assertTrue(removed)
        self.assertEqual(new, 'model: x\ndashboard:\n  port: 9120\nwebapp:\n  public_url: "https://other"\n')

    def test_keeps_later_changes(self):
        later = CFG.replace("model: x", "model: y\nnew_key: 1")
        new, _ = f.config_without_public_url(later, HOST)
        self.assertIn("model: y\nnew_key: 1", new)

    def test_absent_line_is_a_no_op(self):
        text = "dashboard:\n  port: 9120\n"
        self.assertEqual(f.config_without_public_url(text, HOST), (text, False))

    def test_duplicate_line_refuses(self):
        with self.assertRaises(RuntimeError):
            f.config_without_public_url(CFG + '  public_url: "https://host.example.ts.net"\n', HOST)


class LauncherRollbackTest(unittest.TestCase):
    def test_restores_host(self):
        self.assertEqual(f.vbs_with_host("x --host 127.0.0.1 --port 9120 y", "100.1.2.3"),
                         "x --host 100.1.2.3 --port 9120 y")

    def test_already_old_host_is_kept(self):
        t = "x --host 100.1.2.3 --port 9120 y"
        self.assertEqual(f.vbs_with_host(t, "100.1.2.3"), t)

    def test_refuses_batch2_launcher(self):
        with self.assertRaises(RuntimeError):
            f.vbs_with_host("rtb_dashboard_guard.py --host 127.0.0.1 --port 9120", "100.1.2.3")


class ServeTargetTest(unittest.TestCase):
    def test_single_dashboard_route(self):
        self.assertTrue(f.serve_targets_dashboard("https://h (tailnet only)\n|-- / proxy http://127.0.0.1:9120\n"))

    def test_other_target_or_many_routes(self):
        self.assertFalse(f.serve_targets_dashboard("|-- / proxy http://127.0.0.1:8000\n"))
        self.assertFalse(f.serve_targets_dashboard(
            "|-- / proxy http://127.0.0.1:9120\n|-- /x proxy http://127.0.0.1:8000\n"))


class OwnerTreeTest(unittest.TestCase):
    def test_owner_is_root_or_descendant(self):
        self.assertTrue(f.owner_in_dashboard_tree(10, {10}, parents=[]))
        self.assertTrue(f.owner_in_dashboard_tree(12, {10}, parents=[11, 10, 1]))

    def test_foreign_owner(self):
        self.assertFalse(f.owner_in_dashboard_tree(50, {10}, parents=[40, 1]))


if __name__ == "__main__":
    unittest.main()
