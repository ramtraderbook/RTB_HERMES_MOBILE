import threading
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer
from unittest.mock import patch

from engram_client import EngramClient, StoreIdentityError
from tests.engram_harness import EngramHarness


class EngramClientTests(unittest.TestCase):
    def test_round_trip_and_identity(self):
        with EngramHarness() as server:
            client = EngramClient(server.url, server.token, 3)
            self.assertEqual(client.health()['status'], 'ok')
            identity = client.discover_store_identity()
            for invalid in (None, '', '  '):
                with self.assertRaises(StoreIdentityError):
                    client.ensure_store_identity(invalid)
            self.assertEqual(client.ensure_store_identity(identity), identity)
            with self.assertRaises(StoreIdentityError):
                client.ensure_store_identity('different')
            first = client.save('Unique zebra', 'first content', project='test', type='discovery', topic_key='test-key')
            self.assertEqual(client.get(first)['content'], 'first content')
            self.assertTrue(any(item['id'] == first for item in client.search('zebra', project='test', limit=10)))
            second = client.save('Unique zebra', 'updated content', project='test', type='discovery', topic_key='test-key')
            self.assertEqual(first, second)
            self.assertEqual(client.get(first)['content'], 'updated content')

    def test_rejects_unsafe_urls_before_request(self):
        with patch('urllib.request.urlopen') as request:
            for url in ('http://127.0.0.1:7437', 'http://example.com:1234'):
                with self.subTest(url=url), self.assertRaises(ValueError):
                    EngramClient(url, 'token', 1)
            request.assert_not_called()

    def test_bearer_header(self):
        headers = []
        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                headers.append(self.headers.get('Authorization'))
                self.send_response(200)
                self.end_headers()
                self.wfile.write(b'{"status":"ok"}')
            def log_message(self, *args):
                pass
        server = HTTPServer(('127.0.0.1', 0), Handler)
        thread = threading.Thread(target=server.serve_forever)
        thread.start()
        try:
            EngramClient(f'http://127.0.0.1:{server.server_port}', 'example-token', 2).health()
        finally:
            server.shutdown()
            thread.join()
            server.server_close()
        self.assertEqual(headers, ['Bearer example-token'])


if __name__ == '__main__':
    unittest.main()
