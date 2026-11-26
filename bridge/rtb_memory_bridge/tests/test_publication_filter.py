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

    def test_assignments(self):
        for key in ('api_key', 'apikey', 'secret', 'token', 'access_token', 'client_secret'):
            for separator in ('=', ':'):
                with self.subTest(key=key, separator=separator):
                    self.assertIn('Possible secret', check('title', f'A long observation {key}{separator}value123').reasons)

    def test_authorization_headers(self):
        for scheme in ('Bearer', 'Basic'):
            with self.subTest(scheme=scheme):
                self.assertIn('Possible secret', check('title', f'Authorization: {scheme} abc123').reasons)

    def test_connection_string(self):
        self.assertIn('Possible secret', check('title', 'Connect using postgres://user:password@host/database').reasons)

    def test_private_markers(self):
        for marker in ('[private]', '<private>', 'PRIVATE:'):
            with self.subTest(marker=marker):
                self.assertFalse(check('title', f'{marker} a long confidential observation').ok)

    def test_dotted_technical_text(self):
        self.assertTrue(check('title', 'version 1.2.3 of module.sub.name').ok)

    def test_new_patterns_do_not_echo_values(self):
        for value in ('api_key=uniquevalue', 'Authorization: Basic uniquevalue',
                      'postgres://user:uniquevalue@host', '[private] uniquevalue'):
            with self.subTest(value=value):
                result = check('title', 'A long observation with ' + value)
                self.assertFalse(result.ok)
                self.assertNotIn('uniquevalue', ' '.join(result.reasons))

    def test_clean_spanish(self):
        result = check('Aprendizaje', 'El equipo acordó documentar las decisiones importantes.')
        self.assertTrue(result.ok)
        self.assertEqual(result.reasons, [])


if __name__ == '__main__':
    unittest.main()
