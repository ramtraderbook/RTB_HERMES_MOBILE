import json
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

os.environ.setdefault("LOCALAPPDATA", tempfile.gettempdir())
import f2b_install_guard as guard


class BackupValidationTest(unittest.TestCase):
    def test_requires_hermes_metadata(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            f2 = root / "f2-123"
            f2.mkdir()
            (f2 / "SHA256SUMS.json").write_text("{}")
            self.assertFalse(guard.valid_backup(f2))
            hermes = root / "hermes-test-123"
            hermes.mkdir()
            (hermes / "SHA256SUMS.json").write_text("{}")
            (hermes / "META.json").write_text(json.dumps({"label": "test"}))
            self.assertTrue(guard.valid_backup(hermes))
            (hermes / "dashboard-service").mkdir()
            with patch.object(guard.sys, "argv", ["guard", str(hermes)]):
                self.assertEqual(guard.main(), 2)


    def test_rollback_rejects_damaged_backup_without_mutation(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            backup = root / "dashboard-service"
            backup.mkdir()
            vbs, live_guard = root / "launcher.vbs", root / "guard.py"
            vbs.write_bytes(b"live")
            live_guard.write_bytes(b"guard")
            (backup / vbs.name).write_bytes(b"damaged")
            (backup / "VBS_SHA256.json").write_text(json.dumps({"sha256": "wrong"}))
            with patch.object(guard, "VBS", vbs), patch.object(guard, "GUARD", live_guard):
                self.assertEqual(guard.rollback(root), 4)
            self.assertEqual(vbs.read_bytes(), b"live")
            self.assertEqual(live_guard.read_bytes(), b"guard")


if __name__ == "__main__":
    unittest.main()
