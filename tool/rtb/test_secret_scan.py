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


if __name__ == '__main__':
    unittest.main()
