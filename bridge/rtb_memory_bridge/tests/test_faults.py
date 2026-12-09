import os
import sqlite3
import tempfile
import unittest
from contextlib import contextmanager
from types import SimpleNamespace
from unittest.mock import patch

from acl import Router
from outbox import Outbox
from service import BridgeService
from tests.test_service import PROFILES, TEXT, KW
from config import load


class FaultTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.env = patch.dict(os.environ, {'LOCALAPPDATA': self.temp.name})
        self.env.start()
        self.addCleanup(self.env.stop)
        config = load({'store': {'url': 'http://127.0.0.1:7447', 'token_env': 'FAULT_TOKEN', 'store_id': 'test'}, 'profiles': PROFILES}, {'FAULT_TOKEN': 'test'})
        self.outbox = Outbox(os.path.join(self.temp.name, 'outbox.db'), clock=lambda: 100)
        self.client = SimpleNamespace(ensure_store_identity=lambda expected: None, save=lambda *a, **kw: 1)
        self.service = BridgeService(config, Router(config.profiles), self.outbox, self.client, clock=lambda: 100)
        self.args = {'title': 'Gold', 'content': TEXT, 'domain': 'markets'}

    def test_timeout_and_server_error_recover_once(self):
        for error in (TimeoutError('timeout'), __import__('urllib.error', fromlist=['HTTPError']).HTTPError('http://127.0.0.1', 503, 'unavailable', {}, None)):
            with self.subTest(error=error):
                # A fresh key for each simulated failure.
                self.args['title'] = type(error).__name__
                self.assertEqual(self.service.publish('analyst', self.args, KW)['status'], 'queued')
                with patch.object(self.client, 'save', side_effect=error):
                    self.assertEqual(self.service.deliver_pending(now=100)['failed'], 1)
                self.assertEqual(self.outbox.status()['failed'], 1)
                with patch.object(self.client, 'save', return_value=1) as save:
                    self.assertEqual(self.service.deliver_pending(now=103)['published'], 1)
                    self.assertEqual(self.service.deliver_pending(now=103)['published'], 0)
                    self.assertEqual(save.call_count, 1)
                self.assertEqual(self.outbox.status()['failed'], 0)

    def test_disk_full_rejects_without_partial_enqueue(self):
        self.assertEqual(self.service.publish('analyst', self.args, KW),
                         {'status': 'queued', 'reasons': []})
        before_counts = self.outbox.status()
        before_rows = self.outbox.pending(100)
        original_connect = self.outbox._connect
        failures = []

        @contextmanager
        def full_database():
            with original_connect() as db:
                pages = db.execute('PRAGMA page_count').fetchone()[0]
                self.assertEqual(db.execute(f'PRAGMA max_page_count = {pages}').fetchone()[0], pages)
                try:
                    yield db
                except sqlite3.OperationalError as error:
                    failures.append(error)
                    raise

        # A large, otherwise valid item requires new SQLite pages. The real
        # outbox opens its own connection, so apply the limit on that handle.
        new_args = {'title': 'Silver', 'content': TEXT * 100, 'domain': 'markets'}
        with patch.object(self.outbox, '_connect', full_database):
            result = self.service.publish('analyst', new_args, KW)
        self.assertEqual(result, {'status': 'rejected', 'reasons': ['outbox unavailable']})
        self.assertEqual(len(failures), 1)
        self.assertEqual(failures[0].sqlite_errorcode, sqlite3.SQLITE_FULL)
        self.assertEqual(self.outbox.status(), before_counts)
        self.assertEqual(self.outbox.pending(161), before_rows)
