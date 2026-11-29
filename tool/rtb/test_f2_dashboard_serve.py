"""Pure-function tests for the F2 batch script (no production calls).

Run: cd tool/rtb && python -m unittest -v
"""
import io
import unittest
from contextlib import redirect_stderr
from unittest.mock import patch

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


class InvocationTest(unittest.TestCase):
    def test_unknown_or_incomplete_rollback_exits_2(self):
        err = io.StringIO()
        with patch.object(f, "dns_name", side_effect=AssertionError("must not run")):
            with redirect_stderr(err):
                self.assertEqual(f.main(["--rollback"]), 2)
                self.assertEqual(f.main(["--rollback", ""]), 2)
                self.assertEqual(f.main(["--no-such"]), 2)
                self.assertEqual(f.main(["--check", "extra"]), 2)
        self.assertIn("usage:", err.getvalue())


class PlatformHealthTest(unittest.TestCase):
    def test_requires_both_connected(self):
        good = {"telegram": {"state": "connected"}, "discord": {"state": "connected"}}
        self.assertTrue(f.platforms_healthy(good))
        self.assertTrue(f.platforms_healthy({
            "channels.telegram": {"state": "connected", "connected": True},
            "channels.discord": {"state": "connected"},
        }))

    def test_error_missing_or_not_connected_fails(self):
        self.assertFalse(f.platforms_healthy({"error": "OSError"}))
        self.assertFalse(f.platforms_healthy({"telegram": {"state": "connected"}}))
        self.assertFalse(f.platforms_healthy({
            "telegram": {"state": "connected"},
            "discord": {"connected": True},
        }))
        self.assertFalse(f.platforms_healthy({
            "telegram": {"state": "connected"},
            "discord": {"state": "reconnecting"},
        }))


class ServeStatusTest(unittest.TestCase):
    def test_nonzero_is_an_error(self):
        class Result:
            returncode = 1
            stdout = ""

        with patch.object(f, "ts", return_value=Result()):
            with self.assertRaises(RuntimeError):
                f.serve_routes()

    def test_empty_status_is_no_routes(self):
        class Result:
            returncode = 0
            stdout = "No serve config\n"

        with patch.object(f, "ts", return_value=Result()):
            self.assertEqual(f.serve_routes(), "")


class PublicUrlEditTest(unittest.TestCase):
    def test_missing_block_does_not_index_none(self):
        with self.assertRaises(RuntimeError):
            f.insert_public_url("webapp:\n  port: 1\n", HOST)

    def test_keeps_crlf(self):
        text = "model: x\r\ndashboard:\r\n  port: 9120\r\nwebapp:\r\n  a: 1\r\n"
        out = f.insert_public_url(text, HOST)
        self.assertIn('public_url: "https://host.example.ts.net"\r\n', out)
        self.assertTrue(out.startswith("model: x\r\n"))
        self.assertNotIn("\n  port", out.replace("\r\n", ""))

    def test_pre_mutation_failure_skips_rollback(self):
        calls = []
        self.assertEqual(f.on_failure(False, RuntimeError("x"), lambda: calls.append(1)), 2)
        self.assertEqual(calls, [])

    def test_post_mutation_failure_rolls_back(self):
        calls = []
        self.assertEqual(f.on_failure(True, RuntimeError("x"), lambda: calls.append(1)), 1)
        self.assertEqual(calls, [1])


class Prod01TaskTest(unittest.TestCase):
    def test_enabled_flag_not_transient_state(self):
        self.assertEqual(f.parse_rtb_task_line("RTB-Flow=True"), "RTB-Flow=True")
        self.assertEqual(f.parse_rtb_task_line("RTB-MT5=False"), "RTB-MT5=False")
        for line in ("RTB-Flow=Ready", "RTB-Flow=Running", "RTB-Flow"):
            with self.assertRaises(RuntimeError):
                f.parse_rtb_task_line(line)

    def test_powershell_nonzero_raises(self):
        class Result:
            def __init__(self, code, out=""):
                self.returncode = code
                self.stdout = out

        def fake(_cmd):
            fake.n += 1
            if fake.n == 2:
                return Result(3, "")
            return Result(0, "1")

        fake.n = 0
        with patch.object(f, "ps", side_effect=fake):
            with self.assertRaises(RuntimeError):
                f.rtb_processes()


if __name__ == "__main__":
    unittest.main()

class EngramProbeTest(unittest.TestCase):
    def test_health_probes_engram_rtb_not_the_historical_store(self):
        import inspect
        src = inspect.getsource(f)
        self.assertIn('http://127.0.0.1:7447/health', src)
        self.assertNotIn('127.0.0.1:7437', src)
