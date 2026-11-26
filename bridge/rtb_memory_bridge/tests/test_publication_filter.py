import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from publication_filter import check

import unittest


class PublicationFilterTests(unittest.TestCase):
    def test_private(self):
        self.assertFalse(check('title', 'A sufficiently long public observation.', private=True).ok)

    def test_empty(self):
        for content in ('', ' \n\t'):
            with self.subTest(content=content):
                self.assertFalse(check('title', content).ok)

    def test_trivial(self):
        self.assertFalse(check('title', '123456789 1234567890').ok)
        self.assertTrue(check('title', '1234567890 1234567890').ok)

    def test_utf8_size(self):
        content = 'á' * 20
        self.assertFalse(check('title', content, max_bytes=39).ok)
        self.assertTrue(check('title', content, max_bytes=40).ok)

    def test_secret_types_and_no_echo(self):
        secrets = [
            '-----BEGIN PRIVATE KEY-----\nabcdef\n-----END PRIVATE KEY-----',
            'Bearer abcdefghijklmnopqrstuvwxyz123456',
            'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0In0.signature123456',
            'AKIAABCDEFGHIJKLMNOP',
            'sk-abcdefghijklmnopqrstuvwxyz',
            'ghp_abcdefghijklmnopqrstuvwxyz',
            'xoxb-abcdefghijklmnopqrstuvwxyz',
            'xoxp-abcdefghijklmnopqrstuvwxyz',
            'password=hunter2', 'password: hunter2', 'pwd=hunter2',
        ]
        for secret in secrets:
            with self.subTest(secret_type=secret.split(' ')[0][:4]):
                for title, content in (('title', 'A long observation containing ' + secret),
                                       (secret, 'A sufficiently long clean observation.')):
                    result = check(title, content)
                    self.assertFalse(result.ok)
                    self.assertTrue(result.reasons)
                    self.assertNotIn(secret, ' '.join(result.reasons))

    def test_clean_spanish(self):
        result = check('Aprendizaje', 'El equipo acordó documentar las decisiones importantes.')
        self.assertTrue(result.ok)
        self.assertEqual(result.reasons, [])


if __name__ == '__main__':
    unittest.main()
