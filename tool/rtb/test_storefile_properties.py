"""storeFile parsing matches java.util.Properties (no keystore is opened)."""
import subprocess
import tempfile
import unittest
from pathlib import Path

import storefile_properties as props


class PropertiesTest(unittest.TestCase):
    def test_last_key_wins_and_backslash_unescape(self):
        text = (
            "# comment\n"
            "storeFile=first/ignored.jks\n"
            "storePassword=secret-value\n"
            "storeFile=C\\:\\\\Users\\\\key.jks\n"
        )
        self.assertEqual(props.store_file(text), r"C:\Users\key.jks")

    def test_continuation_and_unicode(self):
        text = "storeFile=sub/dir\\\\\\" + "\n" + "  a.jks\n"
        self.assertEqual(props.store_file(text), "sub/dir\\a.jks")
        self.assertEqual(props.store_file("storeFile=\\u0043:/keys/a.jks\n"), "C:/keys/a.jks")

    def test_blank_is_missing(self):
        self.assertIsNone(props.store_file("storeFile=   \n"))
        self.assertIsNone(props.store_file("other=1\n"))

    def test_cli_prints_only_the_path(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "key.properties"
            path.write_bytes(b"storePassword=secret-value\r\nstoreFile=rel/a.jks\r\nstoreFile=C:/abs/a.jks\r\n")
            proc = subprocess.run(
                ["python", "-m", "storefile_properties", str(path)],
                cwd=Path(__file__).resolve().parent, capture_output=True, text=True, check=False)
        self.assertEqual(proc.returncode, 0)
        self.assertEqual(proc.stdout, "C:/abs/a.jks\n")
        self.assertNotIn("secret-value", proc.stdout)
        self.assertNotIn("secret-value", proc.stderr)


class DoubleBuildAbsoluteTest(unittest.TestCase):
    def test_shell_treats_drive_prefixes_as_absolute(self):
        script = Path(__file__).resolve().parents[1] / "release" / "double_build.sh"
        text = script.read_text(encoding="utf-8")
        start = text.index("rtb_storefile_is_absolute()")
        end = text.index("KEYSTORE_PATH=", start)
        fn = text[start:end]
        self.assertNotIn("head -n 1", text[text.index("storeFile"):text.index("storeFile") + 800])
        proc = subprocess.run(
            ["bash", "-c", fn + """
rtb_storefile_is_absolute 'C:/keys/a.jks'
rtb_storefile_is_absolute 'C:\\keys\\a.jks'
rtb_storefile_is_absolute '/keys/a.jks'
if rtb_storefile_is_absolute 'keys/a.jks'; then exit 3; fi
if rtb_storefile_is_absolute 'C:keys'; then exit 4; fi
"""],
            capture_output=True, text=True, check=False)
        self.assertEqual(proc.returncode, 0, proc.stderr)


if __name__ == "__main__":
    unittest.main()
