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
