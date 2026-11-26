import os
import sqlite3
import tempfile
import unittest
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
        with patch.object(self.outbox, 'enqueue', side_effect=sqlite3.OperationalError('database or disk is full')):
            self.assertEqual(self.service.publish('analyst', self.args, KW)['status'], 'rejected')
        self.assertEqual(sum(self.outbox.status().values()), 0)
