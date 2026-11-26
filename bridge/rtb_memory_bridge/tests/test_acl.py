import unittest

from acl import Router


class RouterTests(unittest.TestCase):
    def setUp(self):
        self.profiles = {
            'explicit': {'read_domains': ['general'], 'write_domains': ['team'], 'publication': 'explicit'},
            'wildcard': {'read_domains': ['*'], 'write_domains': ['*'], 'publication': 'explicit'},
            'off': {'read_domains': [], 'write_domains': ['team'], 'publication': 'off'},
            'review': {'read_domains': [], 'write_domains': ['team'], 'publication': 'review'},
        }
        self.router = Router(self.profiles)

    def test_unknown_profile_is_denied(self):
        decision = self.router.check('unknown', 'search', 'general')
        self.assertFalse(decision.allowed)
        self.assertTrue(decision.reason)
        self.assertFalse(decision.review)

    def test_read_requires_matching_domain(self):
        self.assertTrue(self.router.check('explicit', 'read', 'general').allowed)
        self.assertFalse(self.router.check('explicit', 'read', 'team').allowed)
        self.assertTrue(self.router.check('wildcard', 'read', 'any').allowed)

    def test_publish_requires_matching_domain(self):
        self.assertTrue(self.router.check('explicit', 'publish', 'team').allowed)
        self.assertFalse(self.router.check('explicit', 'publish', 'general').allowed)
        self.assertTrue(self.router.check('wildcard', 'publish', 'any').allowed)

    def test_publication_off_denies(self):
        self.assertFalse(self.router.check('off', 'publish', 'team').allowed)

    def test_review_routes_to_review(self):
        decision = self.router.check('review', 'publish', 'team')
        self.assertTrue(decision.allowed)
        self.assertTrue(decision.review)
        self.assertFalse(self.router.check('explicit', 'publish', 'team').review)

    def test_empty_domain_denied(self):
        for domain in ('', None):
            for action in ('read', 'publish'):
                with self.subTest(domain=domain, action=action):
                    decision = self.router.check('wildcard', action, domain)
                    self.assertFalse(decision.allowed)
                    self.assertFalse(decision.review)
                    self.assertTrue(decision.reason)

    def test_unknown_action_denied(self):
        self.assertFalse(self.router.check('wildcard', 'search', 'general').allowed)
