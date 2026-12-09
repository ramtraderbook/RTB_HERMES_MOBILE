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
                archive.writestr('classes.dex', b'https://github.com/x\0evil.example')
                archive.writestr('resources.arsc', b'https://huggingface.co/a')
                archive.writestr('lib/arm64-v8a/libx.so', b'https://native.example/a')
            result = self.run_tool('static', apk)
            self.assertEqual(result.returncode, 1, result.stderr)
            for host in ('github.com', 'huggingface.co', 'evil.example', 'native.example'):
                self.assertIn(host, result.stdout)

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
