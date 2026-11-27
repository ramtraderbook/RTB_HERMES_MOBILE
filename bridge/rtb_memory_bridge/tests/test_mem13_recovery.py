import socket
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from acl import Router
from config import BridgeConfig
from engram_client import EngramClient
from outbox import Outbox
from service import BridgeService
from tests.engram_harness import EngramHarness


class Mem13RecoveryTests(unittest.TestCase):
    def test_lost_acknowledgement_survives_service_recreation(self):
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
            self.assertEqual(operations[0], operations[1])
            sessions = [data for path, data in requests if path == '/sessions']
            observations = [data for path, data in requests if path == '/observations']
            self.assertEqual(len(sessions), 2)
            self.assertEqual(sessions[0], sessions[1])
            self.assertEqual(observations[0], observations[1])
            self.assertEqual(observations[0]['operation_id'], operations[0])
            self.assertEqual(observations[0]['session_id'], sessions[0]['id'])
            self.assertEqual(delivery_ids[0], delivery_ids[1])
            result = service.search('analyst', {'query': 'weekly resistance', 'domain': 'markets'})
            self.assertEqual(result['status'], 'ok')
            self.assertEqual(len(result['results']), 1)
            self.assertEqual(result['results'][0]['id'], delivery_ids[0])
            recovered = client.get(delivery_ids[0])
            self.assertEqual(recovered['content'], first['content'])
            self.assertEqual(recovered['revision_count'], first['revision_count'])
            self.assertEqual(len(client.search('weekly resistance', project='rtb', limit=20)), 1)


if __name__ == '__main__':
    unittest.main()
