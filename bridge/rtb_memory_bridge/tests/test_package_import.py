"""Hermes loads the plugin as a package (``import rtb_memory_bridge``) from the
plugins directory, not with the plugin directory on sys.path."""
import subprocess
import sys
import unittest
from pathlib import Path


class PackageImportTest(unittest.TestCase):
    def test_imports_as_a_package_from_the_parent_directory(self):
        parent = Path(__file__).resolve().parents[2]
        code = "import rtb_memory_bridge as p; assert callable(p.register); print('ok')"
        result = subprocess.run([sys.executable, "-c", code], cwd=parent, capture_output=True,
                                text=True, env={"PYTHONDONTWRITEBYTECODE": "1", "SYSTEMROOT": __import__("os").environ.get("SYSTEMROOT", "")})
        self.assertEqual(result.returncode, 0, result.stderr[-500:])
        self.assertIn("ok", result.stdout)


if __name__ == "__main__":
    unittest.main()
