import json
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

import sys
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import dashboard_api as api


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

    def test_missing_owner_denied(self):
        self.service.config.profiles = {}
        for result in (api.owner_status(self.service), api.owner_search(self.service, '', 'shared', 5), api.owner_get(self.service, '42'), api.owner_request(self.service, self.config, '42', 'correct', 'alice', True, 'note')):
            self.assertEqual(result['status'], 'denied')

    def test_requests_are_authorized_confirmed_and_audited(self):
        for action, actor, confirm in [('archive', 'alice', False), ('request_deletion', 'alice', False), ('archive', '', True), ('correct', 'mallory', True), ('unknown', 'alice', True)]:
            self.assertEqual(api.owner_request(self.service, self.config, '42', action, actor, confirm, 'note')['status'], 'denied')
        self.assertEqual(list(Path(self.tmp.name).iterdir()), [])
        self.assertEqual(api.owner_request(self.service, SimpleNamespace(dashboard_users=[]), '42', 'correct', 'alice', True, 'note')['status'], 'denied')
        self.assertEqual(api.owner_request(self.service, self.config, '42', 'archive', 'alice', True, 'note')['status'], 'queued')
        files = list(Path(self.tmp.name).glob('*.jsonl'))
        self.assertEqual(len(files), 1)
        record = json.loads(files[0].read_text(encoding='utf-8'))
        self.assertEqual(record, {'time': 123, 'actor': 'alice', 'action': 'archive', 'id': '42', 'note': 'note'})


class Stub:
    def __init__(self, path):
        self.config = SimpleNamespace(profiles={'owner': {'read_domains': ['*']}})
        self.outbox = SimpleNamespace(db_path=str(path))
        self.clock = lambda: 123

    def status(self, principal):
        assert principal == 'owner'
        return {'store': 'available', 'outbox': {}}

    def search(self, principal, args):
        assert principal == 'owner' and args == {'query': 'hello', 'domain': 'shared', 'limit': 5}
        return {'status': 'ok', 'results': [{'topic_key': 'rtb/shared/key'}]}

    def get(self, principal, args):
        assert principal == 'owner' and args == {'id': '42'}
        return {'status': 'ok', 'observation': {'id': '42', 'content': 'content\n\n---\nprofile: bot | domain: shared | session: s | conversation: c | claimed_source: source'}}
