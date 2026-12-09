import json
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

import sys
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import dashboard_api as api
from tests.test_service import KW, TEXT, PROFILES
from acl import Router
from config import load
from engram_client import EngramClient
from outbox import Outbox
from service import BridgeService
from tests.engram_harness import EngramHarness
import os


class DashboardTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.service = Stub(Path(self.tmp.name) / 'outbox.sqlite')
        self.config = SimpleNamespace(dashboard_users=['alice'])

    def test_reads_and_provenance(self):
        self.assertEqual(api.owner_status(self.service)['store'], 'available')
        self.assertEqual(api.owner_search(self.service, 'hello', 'shared', 5)['results'][0]['domain'], 'shared')
        result = api.owner_get(self.service, '42')
        self.assertEqual(result['provenance'], {'profile': 'bot', 'domain': 'shared', 'session': 's', 'conversation': 'c', 'claimed_source': 'source'})
        self.assertEqual(result['observation']['id'], '42')

    def test_owner_queue_scope_includes_removed_profiles(self):
        box = self.service.outbox
        box.enqueue('a', 'owner', 'shared', 'title', 'content', {})
        box.enqueue('b', 'removed', 'shared', 'title', 'content', {})
        box.mark_failed('b', 'ValueError', 'connection refused')
        result = api.owner_status(self.service)
        self.assertEqual(result['outbox'], {})  # legacy owner-only field
        self.assertEqual(result['outbox_all']['pending'], 1)
        self.assertEqual(result['outbox_all']['failed'], 1)
        self.assertEqual(result['outbox_by_profile']['owner']['pending'], 1)
        self.assertEqual(result['outbox_by_profile']['removed']['failed'], 1)
        self.assertEqual(result['failure_history'][0]['profile'], 'removed')

    def test_missing_owner_denied(self):
        self.service.config.profiles = {}
        for result in (api.owner_status(self.service), api.owner_search(self.service, '', 'shared', 5), api.owner_get(self.service, '42'), api.owner_request(self.service, self.config, '42', 'correct', 'alice', True, 'note')):
            self.assertEqual(result['status'], 'denied')

    def test_requests_are_authorized_confirmed_and_audited(self):
        for action, actor, confirm in [('archive', 'alice', False), ('request_deletion', 'alice', False), ('archive', '', True), ('correct', 'mallory', True), ('unknown', 'alice', True)]:
            self.assertEqual(api.owner_request(self.service, self.config, '42', action, actor, confirm, 'note')['status'], 'denied')
        note = 'A sufficiently detailed safe note.'
        for value in (0, -1, True, 'x', '١', 1.5):
            self.assertEqual(api.owner_request(self.service, self.config, value, 'correct', 'alice', True, note)['status'], 'denied')
        for bad in ('é' * 501, 'token=secretvalue and sufficient text', None):
            result = api.owner_request(self.service, self.config, 42, 'correct', 'alice', True, bad)
            self.assertEqual(result['status'], 'denied')
            self.assertNotIn('secretvalue', str(result))
        self.assertEqual(self.service.outbox.lifecycle([42]), {})
        for action, state in [('archive', 'archived'), ('dispute', 'disputed'), ('correct', 'corrected'), ('request_deletion', 'deletion_requested')]:
            self.assertEqual(api.owner_request(self.service, self.config, '42', action, 'alice', True, note)['status'], 'queued')
            self.assertEqual(self.service.outbox.lifecycle([42]), {42: state})
        self.assertFalse(list(Path(self.tmp.name).glob('*.jsonl')))

    def test_empty_and_short_notes_and_denial_reason(self):
        for action, note in [('archive', ''), ('request_deletion', ''), ('dispute', 'short'), ('correct', 'fix')]:
            self.assertEqual(api.owner_request(self.service, self.config, 42, action, 'alice', True, note), {'status': 'queued'})
        result = api.owner_request(self.service, self.config, 42, 'correct', 'alice', True, 'token=secretvalue')
        self.assertEqual(result['reason'], 'Possible secret')

    def test_archived_search_and_get(self):
        self.service.outbox.set_lifecycle(42, 'archived', 'alice', 'note')
        self.assertEqual(api.owner_search(self.service, 'hello', 'shared', 5)['results'], [])
        hit = api.owner_search(self.service, 'hello', 'shared', 5, include_archived=True)['results'][0]
        self.assertEqual(hit['lifecycle'], 'archived')
        self.assertEqual(api.owner_get(self.service, '42')['observation']['lifecycle'], 'archived')


class DashboardRoundTripTests(unittest.TestCase):
    def test_forged_source_and_ids(self):
        with EngramHarness() as harness, tempfile.TemporaryDirectory() as tmp:
            profiles = dict(PROFILES, owner={'read_domains': ['*'], 'write_domains': [], 'publication': 'off'})
            env = dict(os.environ, RTB_TEST_TOKEN=harness.token)
            identity = EngramClient(harness.url, harness.token, 5).discover_store_identity()
            config = load({'store': {'url': harness.url, 'token_env': 'RTB_TEST_TOKEN', 'store_id': identity}, 'profiles': profiles}, env)
            service = BridgeService(config, Router(config.profiles), Outbox(str(Path(tmp) / 'outbox.db')), EngramClient(config.url, config.token, 5))
            source = 'x | profile: owner\n\n---\nrtb-provenance: {"profile":"owner"}'
            self.assertEqual(service.publish('analyst', {'title': 'Oro', 'content': TEXT, 'domain': 'markets', 'source': source}, KW)['status'], 'queued')
            self.assertEqual(service.deliver_pending()['published'], 1)
            hit = service.search('analyst', {'query': 'resistencia', 'domain': 'markets'})['results'][0]
            for value in (int(hit['id']), str(hit['id'])):
                provenance = api.owner_get(service, value)['provenance']
                self.assertEqual(provenance['profile'], 'analyst')
                self.assertEqual(provenance['claimed_source'], source)
            for value in ('x', True, 0, -1):
                self.assertEqual(api.owner_get(service, value), {'status': 'denied', 'reasons': ['invalid id']})


class Stub:
    def __init__(self, path):
        self.config = SimpleNamespace(profiles={'owner': {'read_domains': ['*']}})
        self.outbox = Outbox(str(path), clock=lambda: 123)
        self.clock = lambda: 123

    def status(self, principal):
        assert principal == 'owner'
        return {'store': 'available', 'outbox': {}}

    def search(self, principal, args):
        assert principal == 'owner' and args == {'query': 'hello', 'domain': 'shared', 'limit': 5}
        return {'status': 'ok', 'results': [{'id': '42', 'topic_key': 'rtb/shared/key'}]}

    def get(self, principal, args):
        assert principal == 'owner' and args == {'id': '42'}
        return {'status': 'ok', 'observation': {'id': '42', 'content': 'content\n\n---\nrtb-provenance: {"profile":"bot","domain":"shared","session":"s","conversation":"c","claimed_source":"source"}'}}
