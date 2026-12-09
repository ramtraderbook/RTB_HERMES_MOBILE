"""Durable operational queue for bridge publications."""
import json
import re
from datetime import datetime, timezone
from contextlib import contextmanager
import sqlite3
import time
import uuid

try:
    from .publication_filter import MAX_ITEM_BYTES
except ImportError:
    from publication_filter import MAX_ITEM_BYTES


# Exception messages are untrusted and may contain arbitrary credentials. Only
# retain a small diagnostic vocabulary; everything else is redacted by default.
_SAFE_WORDS = frozenset('connection refused reset aborted timed out timeout failed failure request response invalid unavailable unreachable network server error missing bad gateway service temporary temporarily closed broken pipe remote host http https ssl certificate verification operation read write retry exceeded limit not found'.split())


def _safe_message(message):
    message = re.sub(r'(?i)\b(?:https?://|authorization\s*[:=]|(?:token|password|secret|api[_-]?key)\s*[:=])\S*(?:\s+\S+)?', ' [redacted] ', str(message))
    words = re.findall(r'[A-Za-z]+|[^A-Za-z]+', message)
    return ''.join(part if part.lower() in _SAFE_WORDS or part.isspace() else '[redacted]' for part in words)[:200]


class OutboxFull(Exception):
    pass


class ItemTooLarge(Exception):
    pass


class Outbox:
    def __init__(self, db_path, *, max_items=1000, max_item_bytes=MAX_ITEM_BYTES, clock=time.time):
        self.db_path = db_path
        self.max_items = max_items
        self.max_item_bytes = max_item_bytes
        self.clock = clock
        with self._connect() as db:
            db.execute('PRAGMA journal_mode=WAL')
            db.execute('''CREATE TABLE IF NOT EXISTS outbox (
                idempotency_key TEXT PRIMARY KEY, profile TEXT, domain TEXT,
                title TEXT, content TEXT, provenance TEXT, state TEXT,
                attempts INTEGER, next_attempt REAL, remote_id TEXT, error TEXT)''')
            db.execute('''CREATE TABLE IF NOT EXISTS lifecycle (
                observation_id INTEGER PRIMARY KEY, state TEXT NOT NULL CHECK(state IN ('archived','disputed','corrected','deletion_requested')),
                note TEXT, actor TEXT, updated REAL)''')
            db.execute('''CREATE TABLE IF NOT EXISTS lifecycle_audit (
                id INTEGER PRIMARY KEY, observation_id INTEGER, action TEXT, actor TEXT, note TEXT, time REAL)''')
            db.execute('BEGIN IMMEDIATE')
            columns = {row['name'] for row in db.execute('PRAGMA table_info(outbox)')}
            for name, kind in [('lease_owner', 'TEXT'), ('lease_until', 'REAL'), ('failure_history', "TEXT NOT NULL DEFAULT '[]'")]:
                if name not in columns:
                    db.execute(f'ALTER TABLE outbox ADD COLUMN {name} {kind}')
            db.execute('CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT)')
            # A published row keeps only its dedupe receipt (key, remote id):
            # the content lives in Engram, not in a second copy here.
            db.execute("UPDATE outbox SET title = '', content = '', provenance = '{}' WHERE state = 'published' AND (content != '' OR title != '')")

    @staticmethod
    def _entry(row):
        entry = dict(row)
        entry.pop('lease_owner', None)
        entry.pop('lease_until', None)
        entry['provenance'] = json.loads(entry['provenance'])
        entry['failure_history'] = json.loads(entry['failure_history'] or '[]')
        return entry

    @contextmanager
    def _connect(self):
        db = sqlite3.connect(self.db_path)
        db.row_factory = sqlite3.Row
        db.execute('PRAGMA busy_timeout=5000')
        try:
            with db:
                yield db
        finally:
            db.close()

    def bind_store(self, store_id):
        """Bind this state file to one Engram store. False when it already
        belongs to another store (its queue and lifecycle ids would be
        replayed or applied to the wrong store); the bridge then stays closed
        until the owner moves the old state file aside."""
        with self._connect() as db:
            db.execute('BEGIN IMMEDIATE')
            row = db.execute("SELECT value FROM meta WHERE key = 'store_id'").fetchone()
            if row is None:
                db.execute("INSERT INTO meta VALUES ('store_id', ?)", (store_id,))
                return True
            return row['value'] == store_id

    def set_lifecycle(self, id, state, actor, note):
        with self._connect() as db:
            db.execute('BEGIN IMMEDIATE')
            now = self.clock()
            db.execute('INSERT INTO lifecycle VALUES (?, ?, ?, ?, ?) ON CONFLICT(observation_id) DO UPDATE SET state=excluded.state, note=excluded.note, actor=excluded.actor, updated=excluded.updated', (id, state, note, actor, now))
            db.execute('INSERT INTO lifecycle_audit (observation_id, action, actor, note, time) VALUES (?, ?, ?, ?, ?)', (id, state, actor, note, now))

    def lifecycle(self, ids):
        ids = list(ids)
        if not ids:
            return {}
        with self._connect() as db:
            return {row['observation_id']: row['state'] for row in db.execute('SELECT observation_id, state FROM lifecycle WHERE observation_id IN (' + ','.join('?' for _ in ids) + ')', ids)}

    def enqueue(self, idempotency_key, profile, domain, title, content, provenance, *, review=False):
        payload = json.dumps([idempotency_key, profile, domain, title, content, provenance], ensure_ascii=False)
        with self._connect() as db:
            db.execute('BEGIN IMMEDIATE')
            row = db.execute('SELECT * FROM outbox WHERE idempotency_key = ?', (idempotency_key,)).fetchone()
            if row:
                return self._entry(row)
            if len(payload.encode('utf-8')) > self.max_item_bytes:
                raise ItemTooLarge()
            # Per-profile quota: one profile cannot fill the queue for all.
            if db.execute("SELECT COUNT(*) FROM outbox WHERE state != 'published' AND profile = ?", (profile,)).fetchone()[0] >= self.max_items:
                raise OutboxFull()
            db.execute('INSERT INTO outbox (idempotency_key, profile, domain, title, content, provenance, state, attempts, next_attempt, remote_id, error) VALUES (?, ?, ?, ?, ?, ?, ?, 0, ?, NULL, NULL)',
                       (idempotency_key, profile, domain, title, content, json.dumps(provenance),
                        'review' if review else 'pending', self.clock()))
            return self._entry(db.execute('SELECT * FROM outbox WHERE idempotency_key = ?', (idempotency_key,)).fetchone())

    def pending(self, now):
        with self._connect() as db:
            db.execute('BEGIN IMMEDIATE')
            owner = uuid.uuid4().hex
            rows = db.execute("SELECT idempotency_key FROM outbox WHERE state IN ('pending', 'failed') AND next_attempt <= ? AND (lease_until IS NULL OR lease_until < ?) ORDER BY rowid", (now, now)).fetchall()
            db.executemany('UPDATE outbox SET lease_owner = ?, lease_until = ? WHERE idempotency_key = ?',
                           [(owner, now + 60, row['idempotency_key']) for row in rows])
            return [self._entry(row) for row in db.execute('SELECT * FROM outbox WHERE lease_owner = ? ORDER BY rowid', (owner,))]

    def mark_published(self, key, remote_id):
        with self._connect() as db:
            db.execute("UPDATE outbox SET state = 'published', remote_id = ?, error = NULL, lease_owner = NULL, lease_until = NULL, title = '', content = '', provenance = '{}' WHERE idempotency_key = ? AND state != 'review'", (remote_id, key))

    def mark_state(self, key, state, error):
        """Move a leased entry out of delivery: 'review' (publication mode
        changed) or 'blocked' (the profile may no longer publish there)."""
        with self._connect() as db:
            db.execute("UPDATE outbox SET state = ?, error = ?, lease_owner = NULL, lease_until = NULL WHERE idempotency_key = ? AND state IN ('pending', 'failed')", (state, error, key))

    def mark_failed(self, key, error, message=''):
        with self._connect() as db:
            db.execute('BEGIN IMMEDIATE')
            row = db.execute("SELECT attempts, failure_history FROM outbox WHERE idempotency_key = ? AND state IN ('pending', 'failed')", (key,)).fetchone()
            if row:
                attempts = row['attempts'] + 1
                delay = min(2 ** min(attempts, 12), 3600)
                now = self.clock()
                history = json.loads(row['failure_history'] or '[]')
                history.append({'attempt': attempts, 'time': datetime.fromtimestamp(now, timezone.utc).isoformat(),
                                'class': error, 'message': _safe_message(message)})
                db.execute("UPDATE outbox SET state = 'failed', attempts = ?, next_attempt = ?, error = ?, failure_history = ?, lease_owner = NULL, lease_until = NULL WHERE idempotency_key = ?", (attempts, now + delay, error, json.dumps(history[-5:]), key))

    def failure_history(self, profile=None):
        with self._connect() as db:
            query = "SELECT idempotency_key, profile, state, failure_history FROM outbox WHERE failure_history != '[]'"
            params = ()
            if profile is not None:
                query += ' AND profile = ?'
                params = (profile,)
            return [{**dict(row), 'failure_history': json.loads(row['failure_history'])} for row in db.execute(query + ' ORDER BY rowid', params)]

    def status_by_profile(self):
        """Return counts for all stored profiles, including removed profiles."""
        with self._connect() as db:
            profiles = [row['profile'] for row in db.execute('SELECT DISTINCT profile FROM outbox ORDER BY profile')]
        return {profile: self.status(profile) for profile in profiles}

    def status(self, profile=None):
        counts = dict.fromkeys(('pending', 'failed', 'published', 'review', 'blocked'), 0)
        with self._connect() as db:
            query = 'SELECT state, COUNT(*) AS count FROM outbox'
            params = ()
            if profile is not None:
                query += ' WHERE profile = ?'
                params = (profile,)
            for row in db.execute(query + ' GROUP BY state', params):
                counts[row['state']] = row['count']
        return counts
