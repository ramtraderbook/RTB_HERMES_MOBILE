import json
import importlib.util
from unittest.mock import patch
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
            self.assertEqual(result.returncode, 2, result.stderr)
            self.assertEqual(result.stdout, '')
            self.assertIn('incomplete scan: lib/abi/oversize.so', result.stderr)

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

    def test_debug_only_entries_are_skipped_and_other_truncation_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            apk = Path(tmp) / 'debug.apk'
            with zipfile.ZipFile(apk, 'w', compression=zipfile.ZIP_DEFLATED) as archive:
                archive.writestr('assets/flutter_assets/kernel_blob.bin', b'https://unknown.example')
                archive.writestr('assets/flutter_assets/isolate_snapshot_data', b'https://other.example')
                archive.writestr('classes.dex', b'https://github.com')
            result = self.run_tool('static', apk)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout, 'automatic github.com\n')
            self.assertIn('skipped: debug-only assets/flutter_assets/kernel_blob.bin', result.stderr)
            self.assertIn('skipped: debug-only assets/flutter_assets/isolate_snapshot_data', result.stderr)

    def test_release_snapshot_is_not_skipped(self):
        with tempfile.TemporaryDirectory() as tmp:
            apk = Path(tmp) / 'release.apk'
            with zipfile.ZipFile(apk, 'w') as archive:
                archive.writestr('assets/flutter_assets/isolate_snapshot_data', b'https://unknown.example')
            result = self.run_tool('static', apk)
            self.assertEqual(result.returncode, 1, result.stderr)
            self.assertEqual(result.stdout, 'unclassified unknown.example\n')

    def test_policy_json_records_justification_and_sources(self):
        policy = json.loads(SCRIPT.with_name('apk-destinations-policy.json').read_text(encoding='utf-8'))
        self.assertTrue(policy)
        for entry in policy:
            self.assertEqual(set(entry), {'host', 'category', 'justification', 'source path'})
            self.assertIn(entry['category'], ('automatic', 'user-initiated', 'inert'))
            self.assertTrue(entry['justification'].strip())
            self.assertTrue(entry['source path'].strip())

    def test_release_example_hosts_and_social_link(self):
        expected = {
            'api.provider.example': 'inert', 'matrix.org': 'inert',
            'mattermost.example.com': 'inert', 'mcp.example': 'inert',
            'meu-servidor.com': 'inert', 'mi-servidor.com': 'inert',
            'my-server.com': 'inert', 'shop.example.com': 'inert',
            'vt100.net': 'inert', 'www.nw.com': 'inert',
            'x.com': 'user-initiated',
        }
        with tempfile.TemporaryDirectory() as tmp:
            apk = Path(tmp) / 'candidate.apk'
            with zipfile.ZipFile(apk, 'w') as archive:
                archive.writestr('classes.dex', ' '.join('https://' + host for host in expected))
            result = self.run_tool('static', apk)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout, ''.join(
                f'{expected[host]} {host}\n' for host in sorted(expected)))
            self.assertEqual(result.stderr, '')

    def test_local_and_overridden_viewer_defaults(self):
        with tempfile.TemporaryDirectory() as tmp:
            apk = Path(tmp) / 'candidate.apk'
            with zipfile.ZipFile(apk, 'w') as archive:
                archive.writestr('classes.dex', b'https://appassets.androidplatform.net https://www.gstatic.com https://cdn.jsdelivr.net https://unknown.example')
            result = self.run_tool('static', apk)
            self.assertEqual(result.returncode, 1, result.stderr)
            self.assertEqual(result.stdout, 'automatic appassets.androidplatform.net\ninert cdn.jsdelivr.net\nunclassified unknown.example\ninert www.gstatic.com\n')
            self.assertEqual(result.stderr, '')

    def test_representative_inert_sources_remain_unexpected_dynamically(self):
        with tempfile.TemporaryDirectory() as tmp:
            apk = Path(tmp) / 'candidate.apk'
            with zipfile.ZipFile(apk, 'w') as archive:
                archive.writestr('classes.dex', b'https://schemas.android.com https://modelscope.cn https://k2-fsa.github.io https://example.com https://unknown.example')
            result = self.run_tool('static', apk)
            self.assertEqual(result.returncode, 1, result.stderr)
            self.assertEqual(result.stdout, 'inert example.com\ninert k2-fsa.github.io\ninert modelscope.cn\ninert schemas.android.com\nunclassified unknown.example\n')
            self.assertEqual(result.stderr, '')
            capture = Path(tmp) / 'capture.json'
            capture.write_text('["modelscope.cn"]', encoding='utf-8')
            result = self.run_tool('dynamic', capture)
            self.assertEqual(result.returncode, 1)
            self.assertEqual(result.stdout, 'UNEXPECTED modelscope.cn\n')
            self.assertEqual(result.stderr, '')

    def test_draft_hosts_are_inert_but_unknown_still_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            apk = Path(tmp) / 'candidate.apk'
            with zipfile.ZipFile(apk, 'w') as archive:
                archive.writestr('classes.dex', b'https://aomedia.org https://android.googlesource.com https://unknown.example')
            result = self.run_tool('static', apk)
            self.assertEqual(result.returncode, 1, result.stderr)
            self.assertEqual(result.stdout, 'inert android.googlesource.com\ninert aomedia.org\nunclassified unknown.example\n')
            self.assertEqual(result.stderr, '')

    def test_inert_policy_load_and_reject_missing_evidence(self):
        spec = importlib.util.spec_from_file_location('destinations', SCRIPT)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'policy.json'
            entry = {'host': 'inert.example', 'category': 'inert',
                     'justification': 'Namespace URI', 'source path': 'assets/example.xml'}
            path.write_text(json.dumps([entry]), encoding='utf-8')
            with patch.object(module, 'POLICY', path):
                self.assertEqual(module.policy_hosts()['inert'], {'inert.example'})
                entry['justification'] = ''
                path.write_text(json.dumps([entry]), encoding='utf-8')
                with self.assertRaises(ValueError):
                    module.policy_hosts()

    def test_empty_capture_fails_closed(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'hosts.json'
            path.write_text('[]', encoding='utf-8')
            result = self.run_tool('dynamic', path)
            self.assertNotEqual(result.returncode, 0)


if __name__ == '__main__':
    unittest.main()
