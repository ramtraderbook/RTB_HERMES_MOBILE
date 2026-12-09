import tempfile
import unittest
from pathlib import Path

from outbox import Outbox, OutboxFull, ItemTooLarge


class OutboxTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.path = str(Path(self.tmp.name) / 'outbox.db')
        self.now = 100
        self.box = Outbox(self.path, clock=lambda: self.now)

    def put(self, key='key', **kwargs):
        return self.box.enqueue(key, 'profile', 'domain', 'title', 'content', {'source': 'test'}, **kwargs)

    def test_idempotency_and_durability(self):
        entry = self.put()
        self.assertEqual(entry, self.put())
        self.assertEqual([entry], Outbox(self.path).pending(self.now))

    def test_failure_history_survives_success_and_is_bounded(self):
        self.put()
        for attempt in range(7):
            self.now = 100 + attempt
            self.box.mark_failed('key', 'ValueError', 'request failed token=sk-' + 'A' * 40)
        self.box.mark_published('key', 'remote')
        entry = self.put()
        self.assertEqual('published', entry['state'])
        self.assertIsNone(entry['error'])
        history = entry['failure_history']
        self.assertEqual([3, 4, 5, 6, 7], [item['attempt'] for item in history])
        self.assertEqual('1970-01-01T00:01:46+00:00', history[-1]['time'])
        self.assertEqual('ValueError', history[-1]['class'])
        self.assertNotIn('sk-' + 'A' * 40, str(history))
        self.assertLessEqual(len(history[-1]['message']), 200)

    def test_additive_migration_of_previous_schema(self):
        import sqlite3
        path = str(Path(self.tmp.name) / 'old.db')
        from contextlib import closing
        with closing(sqlite3.connect(path)) as db:
            db.execute('''CREATE TABLE outbox (idempotency_key TEXT PRIMARY KEY, profile TEXT, domain TEXT,
                title TEXT, content TEXT, provenance TEXT, state TEXT, attempts INTEGER,
                next_attempt REAL, remote_id TEXT, error TEXT, lease_owner TEXT, lease_until REAL)''')
            db.execute("INSERT INTO outbox VALUES ('old', 'profile', 'domain', 'title', 'content', '{}', 'failed', 2, 0, NULL, 'ValueError', NULL, NULL)")
            db.commit()
        box = Outbox(path)
        entry = box.enqueue('old', 'profile', 'domain', 'ignored', 'ignored', {})
        self.assertEqual(('content', 2, 'ValueError', []), (entry['content'], entry['attempts'], entry['error'], entry['failure_history']))
        self.assertEqual(entry, Outbox(path).enqueue('old', 'profile', 'domain', 'ignored', 'ignored', {}))

    def test_backoff_and_published(self):
        self.put()
        self.box.mark_failed('key', 'error')
        self.assertEqual([], self.box.pending(101))
        self.assertEqual(1, len(self.box.pending(102)))
        self.now = 102
        self.box.mark_failed('key', 'error')
        self.assertEqual([], self.box.pending(105))
        self.assertEqual(1, len(self.box.pending(106)))
        self.box.mark_published('key', 'remote')
        self.assertEqual([], self.box.pending(9999))

    def test_review_and_counts(self):
        self.put('review', review=True)
        self.put('pending')
        self.put('failed')
        self.put('published')
        self.box.mark_failed('failed', 'error')
        self.box.mark_published('published', 'remote')
        self.assertEqual({'pending': 1, 'failed': 1, 'published': 1, 'review': 1, 'blocked': 0}, self.box.status())
        self.assertEqual(['pending'], [x['idempotency_key'] for x in self.box.pending(self.now)])

    def test_shared_queue_leases_and_quota(self):
        import sqlite3
        box = Outbox(self.path, max_items=1, clock=lambda: self.now)
        box.enqueue('a', 'p', 'd', 't', 'c', {})
        self.assertEqual(len(box.pending(100)), 1)
        self.assertEqual(box.pending(100), [])
        self.assertEqual(box.pending(160), [])
        self.assertEqual(len(box.pending(161)), 1)
        box.mark_published('a', 'remote')
        box.enqueue('b', 'other', 'd', 't', 'c', {})
        self.assertEqual(box.status('p')['published'], 1)
        self.assertEqual(box.status('other')['pending'], 1)
        db = sqlite3.connect(self.path)
        try:
            self.assertEqual(db.execute('PRAGMA journal_mode').fetchone()[0], 'wal')
        finally:
            db.close()

    def test_lifecycle_persistence_and_atomic_audit(self):
        import sqlite3
        self.box.set_lifecycle(42, 'archived', 'alice', 'note')
        self.assertEqual({42: 'archived'}, Outbox(self.path).lifecycle([42]))
        db = sqlite3.connect(self.path)
        try:
            self.assertEqual(db.execute('SELECT observation_id, action, actor, note FROM lifecycle_audit').fetchall(), [(42, 'archived', 'alice', 'note')])
            db.execute("CREATE TRIGGER fail_audit BEFORE INSERT ON lifecycle_audit BEGIN SELECT RAISE(ABORT, 'failure'); END")
            db.commit()
        finally:
            db.close()
        with self.assertRaises(sqlite3.IntegrityError):
            self.box.set_lifecycle(42, 'disputed', 'alice', 'note')
        self.assertEqual({42: 'archived'}, self.box.lifecycle([42]))

    def test_limits(self):
        box = Outbox(str(Path(self.tmp.name) / 'limits.db'), max_items=1, max_item_bytes=200)
        box.enqueue('a', 'p', 'd', 't', 'c', {})
        with self.assertRaises(OutboxFull):
            box.enqueue('b', 'p', 'd', 't', 'c', {})
        self.assertEqual('a', box.enqueue('a', 'p', 'd', 't', 'c', {})['idempotency_key'])
        box2 = Outbox(str(Path(self.tmp.name) / 'size.db'), max_item_bytes=10)
        with self.assertRaises(ItemTooLarge):
            box2.enqueue('a', 'p', 'd', 't', 'long content', {})
        self.assertEqual({'pending': 0, 'failed': 0, 'published': 0, 'review': 0, 'blocked': 0}, box2.status())
