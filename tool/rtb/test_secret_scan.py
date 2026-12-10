import unittest

import secret_scan


class SecretScanTest(unittest.TestCase):
    def test_reports_path_and_rule_never_the_value(self):
        fake = 'gh' + 'p_' + 'A' * 36
        diff = [
            'commit 0123456789abcdef\n',
            '+++ b/lib/a.dart\n',
            f'+final t = "{fake}";\n',
            '+++ b/lib/b.dart\n',
            '+final ok = "nothing here";\n',
        ]
        hits = list(secret_scan.scan(diff))
        self.assertEqual(hits, [('0123456789ab', 'lib/a.dart', 'github-token')])
        self.assertNotIn(fake, ' '.join(hits[0]))

    def test_removed_lines_are_ignored(self):
        diff = ['commit abc\n', '+++ b/x\n', '-' + '-----BEGIN RSA PRIVATE KEY-----\n']
        self.assertEqual(list(secret_scan.scan(diff)), [])

    def test_git_failure_is_not_a_clean_scan(self):
        import os, tempfile
        with tempfile.TemporaryDirectory() as d:
            cwd = os.getcwd()
            os.chdir(d)  # not a git repository: git log exits non-zero
            try:
                self.assertEqual(secret_scan.main([]), 2)
            finally:
                os.chdir(cwd)

class ArtifactScanTest(unittest.TestCase):
    def test_private_key_artifact_material(self):
        import contextlib, io, pathlib, tempfile, zipfile
        header = '-----BEGIN RSA PRIVATE KEY-----'
        cases = [
            (header + 'A\u00ff', False),
            (header + '\n' + 'A' * 63, False),
            (header + '\n' + 'A' * 32 + '\n' + 'B' * 32, True),
            (header + '\n-----END RSA PRIVATE KEY-----', True),
            (header + '\n-----END EC PRIVATE KEY-----', False),
        ]
        with tempfile.TemporaryDirectory() as d:
            apk = pathlib.Path(d) / 'app.apk'
            for content, found in cases:
                with self.subTest(found=found, length=len(content)):
                    with zipfile.ZipFile(apk, 'w') as archive:
                        archive.writestr('lib/arm64/libapp.so', content.encode())
                    out, err = io.StringIO(), io.StringIO()
                    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                        result = secret_scan.main(['--apk', str(apk)])
                    self.assertEqual(result, int(found))
                    self.assertEqual(out.getvalue(),
                                     'apk lib/arm64/libapp.so private-key\n' if found else '')
                    self.assertEqual(err.getvalue(), f'{int(found)} finding(s)\n')

    def test_source_private_key_header_still_matches(self):
        diff = ['commit abc\n', '+++ b/x\n', '+-----BEGIN RSA PRIVATE KEY-----\n']
        self.assertEqual(list(secret_scan.scan(diff)), [('abc', 'x', 'private-key')])

    def test_artifacts_and_allowlist(self):
        import contextlib, io, pathlib, tempfile, zipfile
        fake = 'gh' + 'p_' + 'A' * 36
        with tempfile.TemporaryDirectory() as d:
            root = pathlib.Path(d)
            evidence = root / 'evidence'
            evidence.mkdir()
            (evidence / 'run.log').write_text(fake, encoding='utf-8')
            apk = root / 'app.apk'
            with zipfile.ZipFile(apk, 'w') as z:
                z.writestr('classes.dex', b'\x00' + fake.encode() + b'\x00')
                z.writestr('AndroidManifest.xml', b'\x00' + fake.encode() + b'\x00')
                z.writestr('lib/arm64/libapp.so', b'\x00' + fake.encode() + b'\x00')
                z.writestr('assets/config.json', '{"value":"' + fake + '"}')
            for args, expected in [(['--evidence', str(evidence)], 1), (['--apk', str(apk)], 4)]:
                out, err = io.StringIO(), io.StringIO()
                with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                    result = secret_scan.main(args)
                self.assertEqual(result, 1)
                self.assertEqual(len(out.getvalue().splitlines()), expected)
                self.assertNotIn(fake, out.getvalue() + err.getvalue())
                allow = root / 'allow.txt'
                allow.write_text(out.getvalue(), encoding='utf-8')
                with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                    self.assertEqual(secret_scan.main(args + ['--allow', str(allow)]), 0)
            (evidence / 'run.log').write_text('clean', encoding='utf-8')
            with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(secret_scan.main(['--evidence', str(evidence)]), 0)

    def test_missing_and_invalid_artifacts_fail_closed(self):
        import contextlib, io, pathlib, tempfile
        with tempfile.TemporaryDirectory() as d:
            bad = pathlib.Path(d) / 'bad.apk'
            bad.write_bytes(b'not a zip')
            for args in (['--evidence', str(pathlib.Path(d) / 'missing')], ['--apk', str(bad)]):
                with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                    self.assertEqual(secret_scan.main(args), 2)

if __name__ == '__main__':
    unittest.main()
