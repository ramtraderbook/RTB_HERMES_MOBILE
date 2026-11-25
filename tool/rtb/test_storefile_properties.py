"""storeFile parsing matches java.util.Properties (no keystore is opened)."""
import io
import subprocess
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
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

    def test_comment_lines_never_continue(self):
        # java.util.Properties: a # or ! line is not continued, even when it
        # ends in an odd number of backslashes.
        text = "# dir C:\\keys\\\nstoreFile=C:/real/key.jks\n"
        self.assertEqual(props.store_file(text), "C:/real/key.jks")
        bang = "! dir C:\\keys\\\nstoreFile=C:/real/key.jks\n"
        self.assertEqual(props.store_file(bang), "C:/real/key.jks")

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


class OutsideCheckoutTest(unittest.TestCase):
    def test_shell_asks_python_outside_root(self):
        script = Path(__file__).resolve().parents[1] / "release" / "double_build.sh"
        text = script.read_text(encoding="utf-8")
        self.assertIn("--outside-root", text)
        self.assertNotIn('readlink -m -- "$KEYSTORE_PATH"', text)

    def test_in_repo_drive_paths_are_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp) / "repo"
            repo.mkdir()
            prop = Path(tmp) / "key.properties"
            forward = repo.as_posix() + "/a.jks"
            backward = str(repo) + "\\a.jks"
            drive, rest = repo.resolve().as_posix().split(":", 1)
            msys_root = "/" + drive.lower() + rest
            # A properties file stores C:\ as C:\\. The parsed value is still C:\...
            for value in (forward, backward.replace("\\", "\\\\")):
                prop.write_bytes(f"storeFile={value}\n".encode("latin-1"))
                err = io.StringIO()
                with redirect_stderr(err):
                    rc = props.main(["storefile_properties.py", "--outside-root", str(repo), str(prop)])
                self.assertEqual(rc, 2, value)
                self.assertIn("inside the checkout", err.getvalue())
                err = io.StringIO()
                with redirect_stderr(err):
                    rc = props.main(["storefile_properties.py", "--outside-root", msys_root, str(prop)])
                self.assertEqual(rc, 2, msys_root)
                self.assertIn("inside the checkout", err.getvalue())
            prop.write_bytes(b"storeFile=C:/keys/outside.jks\n")
            out = io.StringIO()
            with redirect_stdout(out):
                rc = props.main(["storefile_properties.py", "--outside-root", msys_root, str(prop)])
            self.assertEqual(rc, 0)
            self.assertIn("outside.jks", out.getvalue())
            prop.write_bytes(b"storeFile=repo/a.jks\n")
            err = io.StringIO()
            with redirect_stderr(err):
                rc = props.main(["storefile_properties.py", "--outside-root", str(repo), str(prop)])
            self.assertEqual(rc, 2)
            self.assertIn("inside the checkout", err.getvalue())


if __name__ == "__main__":
    unittest.main()
