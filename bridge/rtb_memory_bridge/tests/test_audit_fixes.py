"""Final audit JD-A-010..JD-A-014 through the outbox and the service."""
import os
import sqlite3
import tempfile
import unittest
from contextlib import closing
from unittest.mock import MagicMock

from outbox import Outbox
from service import BridgeService


class _Decision:
    def __init__(self, allowed=True, review=False, reason=''):
        self.allowed, self.review, self.reason = allowed, review, reason


class AuditFixTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.db = os.path.join(self.tmp.name, 'state.sqlite')
        self.box = Outbox(self.db, clock=lambda: 100.0)

    def service(self, decide=lambda *a: _Decision(), store='store-1'):
        config = MagicMock(store_id=store)
        router = MagicMock()
        router.check.side_effect = decide
        client = MagicMock()
        client.save.return_value = {'id': 7}
        return BridgeService(config, router, self.box, client, clock=lambda: 100.0), client

    def test_published_rows_keep_only_a_receipt(self):  # JD-A-010
        self.box.enqueue('k1', 'bot', 'general', 'Title', 'Secret-ish content', {'profile': 'bot'})
        self.box.mark_published('k1', '7')
        with closing(sqlite3.connect(self.db)) as db:
            row = db.execute("SELECT title, content, provenance, remote_id FROM outbox WHERE idempotency_key='k1'").fetchone()
        self.assertEqual(row, ('', '', '{}', '7'))
        # The receipt still deduplicates a repeat.
        self.assertEqual(self.box.enqueue('k1', 'bot', 'general', 'Title', 'Secret-ish content', {})['state'], 'published')

    def test_old_published_rows_are_purged_on_open(self):  # JD-A-010 migration
        self.box.enqueue('k2', 'bot', 'general', 'T', 'C', {})
        with closing(sqlite3.connect(self.db)) as db:
            db.execute("UPDATE outbox SET state='published'")
            db.commit()
        Outbox(self.db)
        with closing(sqlite3.connect(self.db)) as db:
            self.assertEqual(db.execute("SELECT content FROM outbox").fetchone()[0], '')

    def test_quota_is_per_profile(self):
        box = Outbox(os.path.join(self.tmp.name, 'q.sqlite'), max_items=1)
        box.enqueue('a1', 'a', 'general', 'T', 'C', {})
        box.enqueue('b1', 'b', 'general', 'T', 'C', {})  # another profile still fits

    def test_replay_reauthorizes_each_entry(self):  # JD-A-011
        self.box.enqueue('k3', 'revoked', 'general', 'T', 'C', {'profile': 'revoked'})
        self.box.enqueue('k4', 'reviewer', 'general', 'T', 'C', {'profile': 'reviewer'})
        decide = lambda p, a, d: _Decision(allowed=False) if p == 'revoked' else _Decision(review=True)
        svc, client = self.service(decide)
        svc.deliver_pending(now=200.0)
        client.save.assert_not_called()
        self.assertEqual(self.box.status()['blocked'], 1)
        self.assertEqual(self.box.status()['review'], 1)

    def test_state_bound_to_store(self):  # JD-A-012
        self.assertTrue(self.box.bind_store('store-1'))
        self.assertTrue(self.box.bind_store('store-1'))
        self.assertFalse(self.box.bind_store('store-2'))
        svc, client = self.service(store='store-2')
        self.box.enqueue('k5', 'bot', 'general', 'T', 'C', {'profile': 'bot'})
        self.assertEqual(svc.deliver_pending(now=200.0)['status'], 'unavailable')
        client.save.assert_not_called()

    def test_bots_do_not_see_retired_observations(self):  # JD-A-013
        svc, client = self.service()
        client.search.return_value = [
            {'id': 1, 'topic_key': 'rtb/general/a'},
            {'id': 2, 'topic_key': 'rtb/general/b'},
            {'id': 3, 'topic_key': 'rtb/general/c'},
        ]
        self.box.set_lifecycle(1, 'archived', 'owner', '')
        self.box.set_lifecycle(2, 'disputed', 'owner', '')
        out = svc.search('bot', {'domain': 'general', 'query': 'x'})['results']
        self.assertEqual([h['id'] for h in out], [2, 3])
        self.assertEqual(out[0]['lifecycle'], 'disputed')
        client.get.return_value = {'id': 1, 'topic_key': 'rtb/general/a'}
        self.assertEqual(svc.get('bot', {'id': 1})['status'], 'denied')

    def test_missing_and_forbidden_ids_look_the_same_and_status_is_scoped(self):  # JD-A-014 / B-013
        svc, client = self.service()
        client.get.side_effect = ValueError('missing')
        self.assertEqual(svc.get('bot', {'id': 99}), {'status': 'denied', 'reasons': ['not readable']})
        self.box.enqueue('k6', 'other', 'general', 'T', 'C', {})
        self.assertEqual(svc.status('bot')['outbox']['pending'], 0)


if __name__ == '__main__':
    unittest.main()
