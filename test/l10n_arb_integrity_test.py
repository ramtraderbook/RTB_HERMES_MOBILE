"""Every ARB file is valid JSON and keeps the full catalogue (guards against a
truncated write such as the one introduced and reverted in F5 round 1)."""
import json
import unittest
from pathlib import Path

L10N = Path(__file__).resolve().parents[1] / "lib" / "l10n"


class ArbIntegrityTest(unittest.TestCase):
    def test_every_arb_parses_and_is_complete(self):
        en = json.loads((L10N / "app_en.arb").read_text(encoding="utf-8"))
        base = {k for k in en if not k.startswith("@")}
        self.assertGreater(len(base), 5000)
        for arb in sorted(L10N.glob("app_*.arb")):
            data = json.loads(arb.read_text(encoding="utf-8"))
            keys = {k for k in data if not k.startswith("@")}
            self.assertGreater(len(keys), 0.9 * len(base), arb.name)


if __name__ == "__main__":
    unittest.main()
