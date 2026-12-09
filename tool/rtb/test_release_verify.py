import importlib.util
import json
from pathlib import Path
import tempfile
import subprocess
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location('release_verify', Path(__file__).with_name('release_verify.py'))
module = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(module)


class ReleaseVerifyTest(unittest.TestCase):
    def test_existing_apk_version_matches_pubspec(self):
        signature = 'Verified using v2 scheme (APK Signature Scheme v2): true\nSigner #1 certificate SHA-256 digest: ' + 'a' * 64
        for name, code, expected in [('2.0.0', '14037', 0), ('1.4.4', '14037', 1), ('2.0.0', '14036', 1), ('', '14037', 1)]:
            with self.subTest(name=name, code=code), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                (root / 'pubspec.yaml').write_text('name: test\nversion: 2.0.0+14037\n')
                apk = root / 'input.apk'
                apk.write_bytes(b'apk')
                calls = []
                def run(step, args):
                    calls.append((step, args))
                    return {'package': module.PACKAGE, 'version-name': name, 'version-code': code, 'signature': signature}.get(step, '')
                with patch.object(module, 'ROOT', root), patch.object(module, 'run_step', side_effect=run):
                    self.assertEqual(module.main(['version', '--apk', str(apk)]), expected)
                report = json.loads((root / '.toolchain/evidence/release-version/report.json').read_text())
                self.assertEqual(report['status'], 'pass' if expected == 0 else 'fail')
                self.assertEqual(any('version-name' in args for _, args in calls), True)
                if expected:
                    self.assertEqual(report['failed_step'], 'version')
                    self.assertNotIn('signature', [step for step, _ in calls])

    def test_failures_identify_step_and_redact_external_output(self):
        scenarios = [
            ('sign-preflight', False, None), ('build', True, None),
            ('package', True, 'wrong.package'), ('signature', True, None),
            ('secrets', True, None), ('destinations', True, None),
        ]
        order = ['build', 'package', 'signature', 'secrets', 'destinations']
        signature = 'Verified using v2 scheme (APK Signature Scheme v2): true\nSigner #1 certificate SHA-256 digest: ' + 'a' * 64
        for failed, configured, package in scenarios:
            with self.subTest(failed=failed), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                apk = root / 'build/app/outputs/flutter-apk/app-full-release.apk'
                apk.parent.mkdir(parents=True)
                apk.write_bytes(b'apk')
                calls = []
                def run(step, args):
                    calls.append(step)
                    if step == failed and package is None:
                        raise RuntimeError('storePassword=private-password storeFile=/private/key.p12')
                    return {'package': package or 'com.rtb.hermes.mobile', 'signature': signature}.get(step, '')
                with patch.object(module, 'ROOT', root), patch.object(module, 'run_step', side_effect=run), patch.object(module, 'signing_configured', return_value=configured):
                    self.assertEqual(module.main(['failure']), 1)
                expected = [] if failed == 'sign-preflight' else order[:order.index(failed) + 1]
                self.assertEqual(calls, expected)
                directory = root / '.toolchain/evidence/release-failure'
                report = json.loads((directory / 'report.json').read_text())
                self.assertEqual(report['failed_step'], failed)
                for name in ('report.json', 'report.md'):
                    contents = (directory / name).read_text()
                    self.assertNotIn('private-password', contents)
                    self.assertNotIn('/private/key.p12', contents)
                    self.assertIn(failed, contents)

    def test_wrapper_forwards_arguments(self):
        script = str(Path(__file__).with_name('release_verify.sh').resolve()).replace('\\\\', '/')
        with tempfile.TemporaryDirectory() as tmp:
            fake = Path(tmp) / 'python'
            fake.write_text('#!/usr/bin/env bash\nprintf "<%s>\\n" "$@"\n')
            fake.chmod(0o755)
            posix_tmp = tmp.replace('\\', '/')
            if len(posix_tmp) > 2 and posix_tmp[1] == ':':
                posix_tmp = '/' + posix_tmp[0].lower() + posix_tmp[2:]
            command = 'PATH="$1:$PATH" bash "$2" label --apk "a b.apk"'
            result = subprocess.run(['bash', '-c', command, 'test', posix_tmp, script], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout.splitlines(), ['<tool/rtb/release_verify.py>', '<label>', '<--apk>', '<a b.apk>'])

    def test_apksigner_v2_signer_format(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / 'pubspec.yaml').write_text('version: 2.0.0+14037\n')
            apk = root / 'input.apk'
            apk.write_bytes(b'apk')
            signature = ('Verified using v2 scheme (APK Signature Scheme v2): true\n'
                         'Number of signers: 1\nV2 Signer: certificate SHA-256 digest: ' + 'b' * 64 + '\n')
            def run(step, args):
                return {'package': 'com.rtb.hermes.mobile', 'version-name': '2.0.0', 'version-code': '14037', 'signature': signature}.get(step, '')
            with patch.object(module, 'ROOT', root), patch.object(module, 'run_step', side_effect=run):
                self.assertEqual(module.main(['v2', '--apk', str(apk)]), 0)
            report = json.loads((root / '.toolchain/evidence/release-v2/report.json').read_text())
            self.assertEqual(report['signer_sha256'], 'b' * 64)

    def test_destination_findings_reported_on_failure_without_other_output(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / 'pubspec.yaml').write_text('version: 2.0.0+14037\n')
            apk = root / 'input.apk'
            apk.write_bytes(b'apk')
            signature = 'Verified using v2 scheme (APK Signature Scheme v2): true\nSigner #1 certificate SHA-256 digest: ' + 'a' * 64
            def run(args, **kwargs):
                if 'application-id' in args:
                    return subprocess.CompletedProcess(args, 0, 'com.rtb.hermes.mobile\n', '')
                if 'version-name' in args:
                    return subprocess.CompletedProcess(args, 0, '2.0.0\n', '')
                if 'version-code' in args:
                    return subprocess.CompletedProcess(args, 0, '14037\n', '')
                if '--print-certs' in args:
                    return subprocess.CompletedProcess(args, 0, signature, '')
                if 'static' in args:
                    return subprocess.CompletedProcess(args, 1, 'automatic github.com\nunclassified evil.example\nprivate-secret\n', 'private-secret')
                return subprocess.CompletedProcess(args, 0, '', '')
            with patch.object(module, 'ROOT', root), patch.object(module.subprocess, 'run', side_effect=run):
                self.assertEqual(module.main(['hosts', '--apk', str(apk)]), 1)
            directory = root / '.toolchain/evidence/release-hosts'
            report = json.loads((directory / 'report.json').read_text())
            self.assertEqual(report['destinations'], {'automatic': ['github.com'], 'user-initiated': [], 'inert': [], 'unclassified': ['evil.example'], 'unexpected-automatic': []})
            for name in ('report.json', 'report.md'):
                contents = (directory / name).read_text()
                self.assertIn('evil.example', contents)
                self.assertNotIn('private-secret', contents)

    def test_destination_categories_fail_closed(self):
        output = 'automatic github.com\nuser-initiated player.vimeo.com\ninert www.w3.org\nunclassified unknown.example\n'
        self.assertEqual(module.destination_hosts(output), {
            'automatic': ['github.com'], 'user-initiated': ['player.vimeo.com'], 'inert': ['www.w3.org'],
            'unclassified': ['unknown.example'], 'unexpected-automatic': []})

    def test_debug_skips_are_recorded(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / 'pubspec.yaml').write_text('version: 2.0.0+14037\n')
            apk = root / 'input.apk'
            apk.write_bytes(b'apk')
            signature = 'Verified using v2 scheme (APK Signature Scheme v2): true\nSigner #1 certificate SHA-256 digest: ' + 'a' * 64
            def run(step, args):
                if step == 'destinations':
                    return module.DestinationOutput('automatic github.com\n', 'skipped: debug-only assets/flutter_assets/kernel_blob.bin\n')
                return {'package': module.PACKAGE, 'version-name': '2.0.0', 'version-code': '14037', 'signature': signature}.get(step, '')
            with patch.object(module, 'ROOT', root), patch.object(module, 'run_step', side_effect=run):
                self.assertEqual(module.main(['debug', '--apk', str(apk)]), 0)
            report = json.loads((root / '.toolchain/evidence/release-debug/report.json').read_text())
            self.assertEqual(report['destination_debug_skipped_entries'], ['assets/flutter_assets/kernel_blob.bin'])
            self.assertEqual(report['destination_incomplete_entries'], 0)

    def test_incomplete_destination_scan_requires_recorded_override(self):
        for accept in (False, True):
            with self.subTest(accept=accept), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                (root / 'pubspec.yaml').write_text('version: 2.0.0+14037\n')
                apk = root / 'input.apk'
                apk.write_bytes(b'apk')
                signature = 'Verified using v2 scheme (APK Signature Scheme v2): true\nSigner #1 certificate SHA-256 digest: ' + 'a' * 64
                def run(step, args):
                    if step == 'destinations':
                        return module.DestinationOutput('', 'SKIPPED large-entry\nTRUNCATED other-entry')
                    return {'package': module.PACKAGE, 'version-name': '2.0.0', 'version-code': '14037', 'signature': signature}.get(step, '')
                with patch.object(module, 'ROOT', root), patch.object(module, 'run_step', side_effect=run):
                    args = ['incomplete', '--apk', str(apk)] + (['--accept-incomplete'] if accept else [])
                    self.assertEqual(module.main(args), 0 if accept else 1)
                report = json.loads((root / '.toolchain/evidence/release-incomplete/report.json').read_text())
                self.assertEqual(report['destination_incomplete_entries'], 2)
                self.assertEqual(report['accept_incomplete'], accept)
                if not accept:
                    self.assertEqual(report['failed_step'], 'destinations')

    def test_windows_launcher_prefers_batch_file(self):
        with patch.object(module.os, 'name', 'nt'), patch.object(module.shutil, 'which', side_effect=lambda name: {'flutter.bat': 'C:/flutter/bin/flutter.bat', 'flutter': None}[name]):
            self.assertEqual(module.flutter_launcher(), 'C:/flutter/bin/flutter.bat')

    def test_windows_build_uses_resolved_flutter_launcher(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            apk = root / 'build/app/outputs/flutter-apk/app-full-release.apk'
            apk.parent.mkdir(parents=True)
            apk.write_bytes(b'apk')
            calls = []
            def run(step, args):
                calls.append((step, args))
                return {'package': module.PACKAGE, 'signature': 'Verified using v2 scheme (APK Signature Scheme v2): true\nSigner #1 certificate SHA-256 digest: ' + 'a' * 64}.get(step, '')
            with patch.object(module, 'ROOT', root), patch.object(module, 'run_step', side_effect=run), patch.object(module, 'signing_configured', return_value=True), patch.object(module, 'flutter_launcher', return_value='C:/flutter/bin/flutter.bat'):
                self.assertEqual(module.main(['launcher']), 0)
            self.assertEqual(calls[0][1][0], 'C:/flutter/bin/flutter.bat')

    def test_build_order_and_reports(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            apk = root / 'build/app/outputs/flutter-apk/app-full-release.apk'
            apk.parent.mkdir(parents=True)
            apk.write_bytes(b'apk')
            calls = []
            def run(step, args):
                calls.append(step)
                return {'package': 'com.rtb.hermes.mobile', 'signature': 'Verified using v2 scheme (APK Signature Scheme v2): true\nSigner #1 certificate SHA-256 digest: ' + 'a' * 64}.get(step, '')
            with patch.object(module, 'ROOT', root), patch.object(module, 'run_step', side_effect=run), patch.object(module, 'signing_configured', return_value=True):
                self.assertEqual(module.main(['test']), 0)
            self.assertEqual(calls, ['build', 'package', 'signature', 'secrets', 'destinations'])
            report = json.loads((root / '.toolchain/evidence/release-test/report.json').read_text())
            self.assertEqual(report['status'], 'pass')
            self.assertTrue((root / '.toolchain/evidence/release-test/report.md').is_file())

    def test_apk_failure_is_fail_fast_and_redacted(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / 'pubspec.yaml').write_text('version: 2.0.0+14037\n')
            apk = root / 'input.apk'
            apk.write_bytes(b'apk')
            calls = []
            def run(step, args):
                calls.append(step)
                if step == 'signature':
                    raise RuntimeError('secret-material')
                return {'version-name': '2.0.0', 'version-code': '14037'}.get(step, 'com.rtb.hermes.mobile')
            with patch.object(module, 'ROOT', root), patch.object(module, 'run_step', side_effect=run):
                self.assertEqual(module.main(['test', '--apk', str(apk)]), 1)
            self.assertEqual(calls, ['package', 'version-name', 'version-code', 'signature'])
            for name in ('report.json', 'report.md'):
                self.assertNotIn('secret-material', (root / '.toolchain/evidence/release-test' / name).read_text())

if __name__ == '__main__':
    unittest.main()
