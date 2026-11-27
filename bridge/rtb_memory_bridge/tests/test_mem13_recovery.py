import hashlib
import json
import socket
import tempfile
import unittest
from urllib.error import HTTPError
from pathlib import Path
from unittest.mock import patch

from acl import Router
from config import BridgeConfig
from engram_client import EngramClient
from outbox import Outbox
from service import BridgeService
from tests.engram_harness import EngramHarness


class Mem13RecoveryTests(unittest.TestCase):
    def test_fresh_outbox_different_provenance_updates_same_topic(self):
        real_socket = socket.socket

        class CheckedSocket(real_socket):
            def getsockname(self):
                address = super().getsockname()
                if address[1] in (7437, 7447):
                    raise RuntimeError('Reserved port selected for fixture')
                return address

        with patch('tests.engram_harness.socket.socket', CheckedSocket):
            harness = EngramHarness().__enter__()
        self.addCleanup(harness.__exit__, None, None, None)
        client = EngramClient(harness.url, harness.token, 5)
        profiles = {'analyst': {'read_domains': ['markets'], 'write_domains': ['markets'],
                                'publication': 'explicit'}}
        config = BridgeConfig(harness.url, harness.token, client.discover_store_identity(), profiles)
        args = {'title': 'Gold', 'content': 'Gold broke weekly resistance with strong trading volume.',
                'domain': 'markets'}
        operations = []
        original_save = client.save

        def record(*args, **kwargs):
            operations.append(kwargs['operation_id'])
            return original_save(*args, **kwargs)

        client.save = record
        with tempfile.TemporaryDirectory() as directory:
            def service(name):
                return BridgeService(config, Router(profiles), Outbox(str(Path(directory) / name)), client)

            first = service('first.db')
            self.assertEqual(first.publish('analyst', args, {'session_id': 'first'})['status'], 'queued')
            self.assertEqual(first.deliver_pending()['published'], 1)
            before = first.search('analyst', {'query': 'weekly resistance', 'domain': 'markets'})['results'][0]
            second = service('second.db')
            self.assertEqual(second.publish('analyst', args, {'session_id': 'second'})['status'], 'queued')
            self.assertEqual(second.deliver_pending(), {'status': 'ok', 'published': 1, 'failed': 0})
            after = second.search('analyst', {'query': 'weekly resistance', 'domain': 'markets'})['results']
            self.assertEqual(len(after), 1)
            self.assertEqual(after[0]['id'], before['id'])
            self.assertIn('"session":"second"', client.get(before['id'])['content'])
            self.assertNotEqual(operations[0], operations[1])
            key = after[0]['topic_key'].rsplit('/', 1)[-1]
            with self.assertRaises(HTTPError) as conflict:
                client.save('Gold', client.get(before['id'])['content'], project='rtb',
                            type='discovery', topic_key=after[0]['topic_key'], operation_id=key)
            self.assertEqual(conflict.exception.code, 409)
            conflict.exception.close()

    def test_old_write_commit_at_upgrade_boundary(self):
        class CheckedSocket(socket.socket):
            def getsockname(self):
                address = super().getsockname()
                if address[1] in (7437, 7447):
                    raise RuntimeError('Reserved port selected for fixture')
                return address

        with patch('tests.engram_harness.socket.socket', CheckedSocket):
            harness = self.enterContext(EngramHarness())
        old = EngramClient(harness.url, harness.token, 5)
        new = EngramClient(harness.url, harness.token, 5)
        args = ('Copper', 'Copper inventories increased last quarter.')
        fields = dict(project='rtb', type='discovery', topic_key='copper-topic')
        request = new._request
        committed = []

        def interleave(path, data=None):
            if path == '/observations' and not committed:
                committed.append(old.save(*args, **fields, operation_id='queued'))
            return request(path, data)

        with patch.object(new, '_request', side_effect=interleave):
            observation_id = new.save(*args, **fields, operation_id='new', previous_operation_id='queued')
        self.assertEqual(committed, [observation_id])
        self.assertEqual(new.get(observation_id)['revision_count'], 1)

    def test_keyed_upgrade_keeps_the_original_receipt(self):
        self.test_lost_acknowledgement_survives_service_recreation(legacy=True)

    def test_lost_acknowledgement_survives_service_recreation(self, legacy=False):
        real_socket = socket.socket

        class CheckedSocket(real_socket):
            def getsockname(self):
                address = super().getsockname()
                if address[1] in (7437, 7447):
                    raise RuntimeError('Reserved port selected for fixture')
                return address

        # Check the ephemeral port before the harness starts the process.
        with patch('tests.engram_harness.socket.socket', CheckedSocket):
            harness = EngramHarness().__enter__()
        self.addCleanup(harness.__exit__, None, None, None)
        client = EngramClient(harness.url, harness.token, 5)
        profiles = {'analyst': {'read_domains': ['markets'], 'write_domains': ['markets'],
                                'publication': 'explicit'}}
        config = BridgeConfig(harness.url, harness.token, client.discover_store_identity(), profiles)
        now = [100.0]
        delivery_ids = []
        original_save = client.save
        operations = []
        requests = []
        original_request = client._request

        def record_request(path, data=None):
            if path in ('/sessions', '/observations'):
                requests.append((path, dict(data)))
            return original_request(path, data)

        client._request = record_request

        def lose_first_ack(*args, **kwargs):
            if legacy and not delivery_ids:
                kwargs.update(previous_operation_id=None, operation_id=kwargs['topic_key'].rsplit('/', 1)[-1])
            operations.append(kwargs.get('operation_id'))
            result = original_save(*args, **kwargs)
            delivery_ids.append(result)
            if len(delivery_ids) == 1:
                raise OSError('synthetic lost acknowledgement')
            return result

        client.save = lose_first_ack
        with tempfile.TemporaryDirectory() as directory:
            path = str(Path(directory) / 'outbox.db')

            def create_service():
                return BridgeService(config, Router(profiles), Outbox(path, clock=lambda: now[0]),
                                     client, clock=lambda: now[0])

            service = create_service()
            args = {'title': 'Gold', 'content': 'Gold broke weekly resistance with strong trading volume.',
                    'domain': 'markets'}
            self.assertEqual(service.publish('analyst', args, {})['status'], 'queued')
            self.assertEqual(service.deliver_pending(), {'status': 'ok', 'published': 0, 'failed': 1})
            first = client.get(delivery_ids[0])
            self.assertIn(args['content'], first['content'])
            del service
            now[0] += 10
            service = create_service()
            status = service.status('analyst')
            self.assertEqual(status['store'], 'available')
            self.assertEqual(status['outbox']['published'], 1)
            self.assertEqual(status['outbox']['failed'], 0)
            self.assertEqual(len(delivery_ids), 2)
            self.assertTrue(operations[0])
            sessions = [data for path, data in requests if path == '/sessions']
            observations = [data for path, data in requests if path == '/observations']
            self.assertEqual(len(sessions), 2)
            self.assertEqual(sessions[0], sessions[1])
            self.assertEqual(observations[0], observations[1])
            key = observations[0]['topic_key'].rsplit('/', 1)[-1]
            identity = json.dumps(['rtb-publication-v1', key, observations[0]['content']],
                                  ensure_ascii=True, separators=(',', ':'))
            self.assertEqual(observations[0]['operation_id'], key)
            self.assertEqual(operations[0], key if legacy else hashlib.sha256(identity.encode('utf-8')).hexdigest())
            self.assertEqual(observations[0]['session_id'], sessions[0]['id'])
            self.assertEqual(delivery_ids[0], delivery_ids[1])
            result = service.search('analyst', {'query': 'weekly resistance', 'domain': 'markets'})
            self.assertEqual(result['status'], 'ok')
            self.assertEqual(len(result['results']), 1)
            self.assertEqual(result['results'][0]['id'], delivery_ids[0])
            recovered = client.get(delivery_ids[0])
            self.assertEqual(recovered['content'], first['content'])
            self.assertEqual(recovered['revision_count'], first['revision_count'])
            observation = observations[0]
            self.assertEqual(client.save(observation['title'], observation['content'], project=observation['project'],
                                         type=observation['type'], topic_key=observation['topic_key'],
                                         operation_id=key), delivery_ids[0])
            self.assertEqual(client.get(delivery_ids[0])['revision_count'], first['revision_count'])
            self.assertEqual(len(client.search('weekly resistance', project='rtb', limit=20)), 1)


if __name__ == '__main__':
    unittest.main()
