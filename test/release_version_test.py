"""Pin the release identity selected for the first RTB-branded release."""

import re
import unittest
from pathlib import Path


class ReleaseVersionTest(unittest.TestCase):
    def test_release_identity_updates_installed_build(self):
        pubspec = (Path(__file__).resolve().parents[1] / "pubspec.yaml").read_text(encoding="utf-8")
        versions = re.findall(r"^version:\s*(\S+)", pubspec, re.MULTILINE)
        self.assertEqual(versions, ["2.0.4+14041"])
        self.assertGreater(int(versions[0].split("+")[1]), 14040)
