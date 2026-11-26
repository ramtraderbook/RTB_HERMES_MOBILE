"""Durable operational queue for bridge publications."""
import json
from contextlib import contextmanager
import sqlite3
import time


class OutboxFull(Exception):
    pass


class ItemTooLarge(Exception):
    pass


class Outbox:
    def __init__(self, db_path, *, max_items=1000, max_item_bytes=16384, clock=time.time):
        self.db_path = db_path
        self.max_items = max_items
        self.max_item_bytes = max_item_bytes
        self.clock = clock
        with self._connect() as db:
            db.execute('''CREATE TABLE IF NOT EXISTS outbox (
                idempotency_key TEXT PRIMARY KEY, profile TEXT, domain TEXT,
                title TEXT, content TEXT, provenance TEXT, state TEXT,
                attempts INTEGER, next_attempt REAL, remote_id TEXT, error TEXT)''')

    @staticmethod
    def _entry(row):
        entry = dict(row)
        entry['provenance'] = json.loads(entry['provenance'])
        return entry

    @contextmanager
    def _connect(self):
        db = sqlite3.connect(self.db_path)
        db.row_factory = sqlite3.Row
        try:
            with db:
                yield db
        finally:
            db.close()

    def enqueue(self, idempotency_key, profile, domain, title, content, provenance, *, review=False):
        payload = json.dumps([idempotency_key, profile, domain, title, content, provenance], ensure_ascii=False)
        with self._connect() as db:
            db.execute('BEGIN IMMEDIATE')
            row = db.execute('SELECT * FROM outbox WHERE idempotency_key = ?', (idempotency_key,)).fetchone()
            if row:
                return self._entry(row)
            if len(payload.encode('utf-8')) > self.max_item_bytes:
                raise ItemTooLarge()
            if db.execute('SELECT COUNT(*) FROM outbox').fetchone()[0] >= self.max_items:
                raise OutboxFull()
            db.execute('INSERT INTO outbox VALUES (?, ?, ?, ?, ?, ?, ?, 0, ?, NULL, NULL)',
                       (idempotency_key, profile, domain, title, content, json.dumps(provenance),
                        'review' if review else 'pending', self.clock()))
            return self._entry(db.execute('SELECT * FROM outbox WHERE idempotency_key = ?', (idempotency_key,)).fetchone())

    def pending(self, now):
        with self._connect() as db:
            return [self._entry(row) for row in db.execute(
                "SELECT * FROM outbox WHERE state IN ('pending', 'failed') AND next_attempt <= ? ORDER BY rowid", (now,))]

    def mark_published(self, key, remote_id):
        with self._connect() as db:
            db.execute("UPDATE outbox SET state = 'published', remote_id = ?, error = NULL WHERE idempotency_key = ? AND state != 'review'", (remote_id, key))

    def mark_failed(self, key, error):
        with self._connect() as db:
            db.execute('BEGIN IMMEDIATE')
            row = db.execute("SELECT attempts FROM outbox WHERE idempotency_key = ? AND state IN ('pending', 'failed')", (key,)).fetchone()
            if row:
                attempts = row['attempts'] + 1
                delay = min(2 ** min(attempts, 12), 3600)
                db.execute("UPDATE outbox SET state = 'failed', attempts = ?, next_attempt = ?, error = ? WHERE idempotency_key = ?", (attempts, self.clock() + delay, error, key))

    def status(self):
        counts = dict.fromkeys(('pending', 'failed', 'published', 'review'), 0)
        with self._connect() as db:
            for row in db.execute('SELECT state, COUNT(*) AS count FROM outbox GROUP BY state'):
                counts[row['state']] = row['count']
        return counts
