import json
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

SCRIPT = Path(__file__).with_name('apk_destinations.py')


class DestinationsTest(unittest.TestCase):
    def run_tool(self, *args):
        return subprocess.run([sys.executable, str(SCRIPT), *map(str, args)],
                              capture_output=True, text=True)

    def test_static_reports_literals_in_each_supported_entry(self):
        with tempfile.TemporaryDirectory() as tmp:
            apk = Path(tmp) / 'candidate.apk'
            with zipfile.ZipFile(apk, 'w') as archive:
                archive.writestr('classes.dex', b'https://github.com/x\0https://evil.example')
                archive.writestr('resources.arsc', b'https://huggingface.co/a')
                archive.writestr('lib/arm64-v8a/libx.so', b'https://native.example/a')
            result = self.run_tool('static', apk)
            self.assertEqual(result.returncode, 1, result.stderr)
            for host in ('github.com', 'huggingface.co', 'evil.example', 'native.example'):
                self.assertIn(host, result.stdout)

    def test_large_apk_is_streamed_and_reports_truncated_entry(self):
        with tempfile.TemporaryDirectory() as tmp:
            apk = Path(tmp) / 'large.apk'
            with zipfile.ZipFile(apk, 'w', compression=zipfile.ZIP_DEFLATED) as archive:
                for i in range(5):
                    with archive.open('lib/abi/lib%d.so' % i, 'w') as stream:
                        stream.write(b'https://github.com\0')
                        for _ in range(103):
                            stream.write(b'\0' * (1024 * 1024))
                archive.writestr('lib/abi/oversize.so', b'https://github.com\0' + b'\0' * (129 * 1024 * 1024))
            result = self.run_tool('static', apk)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('automatic github.com', result.stdout)
            self.assertIn('TRUNCATED lib/abi/oversize.so', result.stderr)

    def test_static_only_url_literals_and_classifies_hosts(self):
        with tempfile.TemporaryDirectory() as tmp:
            apk = Path(tmp) / 'candidate.apk'
            with zipfile.ZipFile(apk, 'w') as archive:
                archive.writestr('classes.dex', b'android.widget.view example.com https://github.com/x https://www.youtube-nocookie.com/embed/x wss://unknown.example/path https://github.com/again')
            result = self.run_tool('static', apk)
            self.assertEqual(result.returncode, 1, result.stderr)
            self.assertIn('automatic github.com', result.stdout)
            self.assertIn('user-initiated www.youtube-nocookie.com', result.stdout)
            self.assertIn('unclassified unknown.example', result.stdout)
            self.assertNotIn('android.widget.view', result.stdout)
            self.assertNotIn('unclassified example.com', result.stdout)
            self.assertEqual(result.stdout.count('automatic github.com'), 1)

    def test_user_initiated_and_utf16_urls_are_informational(self):
        with tempfile.TemporaryDirectory() as tmp:
            apk = Path(tmp) / 'candidate.apk'
            with zipfile.ZipFile(apk, 'w') as archive:
                archive.writestr('resources.arsc', 'https://player.vimeo.com/video/1'.encode('utf-16le'))
                archive.writestr('classes.dex', b'wss://github.com/x https://example.com@evil.example/path')
            result = self.run_tool('static', apk)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('user-initiated player.vimeo.com', result.stdout)
            self.assertIn('automatic github.com', result.stdout)
            self.assertNotIn('example.com', result.stdout)

    def test_dynamic_json_csv_and_dashboard_exact_match(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'hosts.json'
            path.write_text(json.dumps(['github.com', 'dash.tailnet.test']), encoding='utf-8')
            result = self.run_tool('dynamic', path, '--dashboard', 'dash.tailnet.test')
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('dash.tailnet.test', result.stdout)
            path = Path(tmp) / 'hosts.csv'
            path.write_text('host\ngithub.com\nevil.dash.tailnet.test\n', encoding='utf-8')
            result = self.run_tool('dynamic', path, '--dashboard', 'dash.tailnet.test')
            self.assertEqual(result.returncode, 1, result.stderr)
            self.assertIn('evil.dash.tailnet.test', result.stdout)

    def test_empty_capture_fails_closed(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'hosts.json'
            path.write_text('[]', encoding='utf-8')
            result = self.run_tool('dynamic', path)
            self.assertNotEqual(result.returncode, 0)


if __name__ == '__main__':
    unittest.main()
