"""Tests for the loopback Dashboard launch guard (Judgment Day F2, S2).

Run: python -m unittest tool/rtb/test_dashboard_guard.py
"""
import io
import unittest
from contextlib import redirect_stdout

import dashboard_guard
from dashboard_guard import evaluate


class EvaluateTest(unittest.TestCase):
    def test_https_tailnet_url_allows_launch(self):
        ok, reason = evaluate("https://host.example.ts.net", {})
        self.assertTrue(ok)
        self.assertEqual(reason, "ok")

    def test_missing_public_url_refuses(self):
        self.assertEqual(evaluate("", {}), (False, "public_url_missing"))

    def test_http_url_refuses(self):
        self.assertEqual(evaluate("http://host.example.ts.net", {}), (False, "public_url_not_https"))

    def test_loopback_urls_refuse(self):
        for url in ("https://127.0.0.1", "https://localhost:9120", "https://[::1]"):
            self.assertEqual(evaluate(url, {}), (False, "public_url_loopback"), url)

    def test_desktop_exemption_refuses(self):
        self.assertEqual(
            evaluate("https://host.example.ts.net", {"HERMES_DESKTOP": "1"}),
            (False, "desktop_exemption_set"),
        )

    def test_reason_never_contains_the_url(self):
        for url in ("", "http://secret-host.ts.net", "https://127.0.0.1"):
            _, reason = evaluate(url, {})
            self.assertNotIn("secret-host", reason)


class _Result:
    def __init__(self, code, out=""):
        self.returncode = code
        self.stdout = out
        self.stderr = ""


class FakeTailscale:
    def __init__(self, script):
        self.script = list(script)
        self.calls = []

    def __call__(self, cmd, **_kwargs):
        self.calls.append(list(cmd))
        code, out = self.script.pop(0)
        return _Result(code, out)


class MainRefusalTest(unittest.TestCase):
    def _run(self, fake, url=""):
        buf = io.StringIO()
        with redirect_stdout(buf):
            rc = dashboard_guard.main(
                env={}, resolve=lambda: url, run=fake, tailscale="tailscale")
        return rc, buf.getvalue()

    def test_refusal_removes_a_route_and_checks_the_result(self):
        fake = FakeTailscale([
            (0, "|-- / proxy http://127.0.0.1:9120\n"),
            (0, ""),
            (0, "No serve config\n"),
        ])
        rc, out = self._run(fake, "http://secret-host.ts.net/hidden")
        self.assertEqual(rc, 3)
        self.assertEqual([call[-1] for call in fake.calls], ["status", "off", "status"])
        self.assertIn("Serve route removed", out)
        self.assertNotIn("secret-host", out)

    def test_already_absent_does_not_remove_again(self):
        fake = FakeTailscale([(0, "No serve config\n")])
        rc, out = self._run(fake)
        self.assertEqual(rc, 3)
        self.assertEqual(len(fake.calls), 1)
        self.assertIn("already absent", out)
        self.assertNotIn("recovery:", out)

    def test_failed_removal_prints_recovery(self):
        fake = FakeTailscale([
            (0, "|-- / proxy http://127.0.0.1:9120\n"),
            (1, ""),
        ])
        rc, out = self._run(fake)
        self.assertEqual(rc, 3)
        self.assertIn("recovery:", out)
        self.assertIn("--set-path=/", out)
        self.assertIn(" off", out)
        self.assertNotIn("Serve route removed", out)

    def test_failed_status_does_not_call_off(self):
        fake = FakeTailscale([(7, "")])
        rc, out = self._run(fake)
        self.assertEqual(rc, 3)
        self.assertEqual(len(fake.calls), 1)
        self.assertIn("recovery:", out)

    def test_other_target_is_not_removed(self):
        fake = FakeTailscale([(0, "|-- / proxy http://127.0.0.1:8000\n")])
        rc, out = self._run(fake)
        self.assertEqual(rc, 3)
        self.assertEqual([call[-1] for call in fake.calls], ["status"])
        self.assertIn("recovery:", out)
        self.assertNotIn("Serve route removed", out)

    def test_extra_route_is_not_removed(self):
        fake = FakeTailscale([(
            0, "|-- / proxy http://127.0.0.1:9120\n|-- /x proxy http://127.0.0.1:8000\n")])
        rc, out = self._run(fake)
        self.assertEqual(rc, 3)
        self.assertEqual([call[-1] for call in fake.calls], ["status"])
        self.assertIn("recovery:", out)

    def test_tailscale_oserror_prints_recovery(self):
        def boom(_cmd, **_kwargs):
            raise FileNotFoundError("tailscale")

        rc, out = self._run(boom)
        self.assertEqual(rc, 3)
        self.assertIn("failed to start", out)
        self.assertIn("recovery:", out)
        self.assertIn("public_url_missing", out)

    def test_allowed_url_does_not_call_tailscale(self):
        fake = FakeTailscale([])
        rc, out = self._run(fake, "https://host.example.ts.net")
        self.assertEqual(rc, 0)
        self.assertEqual(fake.calls, [])
        self.assertIn("dashboard-guard: ok", out)


if __name__ == "__main__":
    unittest.main()
