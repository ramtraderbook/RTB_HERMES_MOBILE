"""Tests for the loopback Dashboard launch guard (Judgment Day F2, S2).

Run: python -m unittest tool/rtb/test_dashboard_guard.py
"""
import unittest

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


if __name__ == "__main__":
    unittest.main()
