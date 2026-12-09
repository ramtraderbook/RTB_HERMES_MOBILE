import os
import tempfile
import unittest
from pathlib import Path

from acl import Router
from config import load
from engram_client import EngramClient
from outbox import Outbox
from service import UNAVAILABLE, BridgeService
from tests.engram_harness import EngramHarness

PROFILES = {
    "analyst": {"read_domains": ["markets"], "write_domains": ["markets"], "publication": "explicit"},
    "writer": {"read_domains": ["notes"], "write_domains": ["notes"], "publication": "review"},
    "general": {"read_domains": ["*"], "write_domains": [], "publication": "off"},
}
KW = {"session_id": "s-1", "conversation_id": "c-1", "task_id": "t-1"}
TEXT = "El oro rompió la resistencia semanal con volumen creciente en Londres."


class ServiceTests(unittest.TestCase):
    def setUp(self):
        self.harness = EngramHarness().__enter__()
        self.addCleanup(self.harness.__exit__, None, None, None)
        self.tmp = tempfile.mkdtemp()
        os.environ["RTB_TEST_TOKEN"] = self.harness.token
        self.addCleanup(os.environ.pop, "RTB_TEST_TOKEN", None)

    def service(self, store_id=None):
        if store_id is None:
            store_id = EngramClient(self.harness.url, self.harness.token, 5).discover_store_identity()
        config = load({"store": {"url": self.harness.url, "token_env": "RTB_TEST_TOKEN", "store_id": store_id},
                       "profiles": PROFILES}, dict(os.environ))
        outbox = Outbox(str(Path(self.tmp) / "outbox.db"))
        client = EngramClient(config.url, config.token, 5)
        return BridgeService(config, Router(config.profiles), outbox, client), outbox

    def test_denied_profile_and_off_mode(self):
        service, _ = self.service()
        self.assertEqual(service.publish("stranger", {"title": "x", "content": TEXT, "domain": "markets"}, KW)["status"], "denied")
        self.assertEqual(service.publish("general", {"title": "x", "content": TEXT, "domain": "markets"}, KW)["status"], "denied")

    def test_secret_is_rejected_without_echo(self):
        service, _ = self.service()
        secret = "sk-" + "A" * 40
        result = service.publish("analyst", {"title": "k", "content": TEXT + " " + secret, "domain": "markets"}, KW)
        self.assertEqual(result["status"], "rejected")
        self.assertNotIn(secret, str(result))

    def test_outbox_limits_return_rejections(self):
        service, outbox = self.service()
        args = {'title': 'Oro', 'content': 'a' * 16300, 'domain': 'markets'}
        self.assertEqual(service.publish('analyst', args, KW), {'status': 'rejected', 'reasons': ['too large']})
        self.assertEqual(outbox.status()['pending'], 0)
        outbox.max_items = 0
        args['content'] = TEXT
        self.assertEqual(service.publish('analyst', args, KW), {'status': 'rejected', 'reasons': ['outbox full']})
        self.assertEqual(outbox.status()['pending'], 0)

    def test_source_filter_and_size(self):
        service, outbox = self.service()
        for source in ('sk-' + 'A' * 40, 'é' * 129):
            result = service.publish('analyst', {'title': 'Oro', 'content': TEXT, 'domain': 'markets', 'source': source}, KW)
            self.assertEqual(result['status'], 'rejected')
            self.assertEqual(outbox.status()['pending'], 0)

    def test_get_id_validation(self):
        service, _ = self.service()
        for value in ('x', True, 0, -1):
            self.assertEqual(service.get('analyst', {'id': value}), {'status': 'denied', 'reasons': ['invalid id']})
        service.publish('analyst', {'title': 'Oro', 'content': TEXT, 'domain': 'markets'}, KW)
        service.deliver_pending()
        hit = service.search('analyst', {'query': 'resistencia', 'domain': 'markets'})['results'][0]
        for value in (int(hit['id']), str(hit['id'])):
            self.assertEqual(service.get('analyst', {'id': value})['status'], 'ok')

    def test_review_is_held(self):
        service, outbox = self.service()
        self.assertEqual(service.publish("writer", {"title": "n", "content": TEXT, "domain": "notes"}, KW)["status"], "review")
        self.assertEqual(service.deliver_pending()["published"], 0)
        self.assertEqual(outbox.status()["review"], 1)

    def test_delivered_once_and_republish_is_not_duplicated(self):
        service, _ = self.service()
        args = {"title": "Oro", "content": TEXT, "domain": "markets", "profile": "general"}
        self.assertEqual(service.publish("analyst", args, KW)["status"], "queued")
        self.assertEqual(service.deliver_pending()["published"], 1)
        self.assertEqual(service.publish("analyst", args, KW)["status"], "queued")
        service.deliver_pending()
        hits = service.search("analyst", {"query": "resistencia", "domain": "markets"})["results"]
        self.assertEqual(len(hits), 1)
        self.assertIn('"profile":"analyst"', hits[0]["content"])  # args "profile" ignored

    def test_identity_mismatch_keeps_items_pending(self):
        service, outbox = self.service(store_id="not-this-store")
        service.publish("analyst", {"title": "Oro", "content": TEXT, "domain": "markets"}, KW)
        result = service.deliver_pending()
        self.assertEqual(result["status"], "unavailable")
        self.assertEqual(result["message"], UNAVAILABLE)
        self.assertEqual(outbox.status()["pending"], 1)

    def test_search_is_limited_to_readable_domains(self):
        service, _ = self.service()
        service.publish("analyst", {"title": "Oro", "content": TEXT, "domain": "markets"}, KW)
        service.deliver_pending()
        self.assertEqual(service.search("writer", {"query": "resistencia", "domain": "markets"})["status"], "denied")
        self.assertEqual(len(service.search("general", {"query": "resistencia", "domain": "markets"})["results"]), 1)
        self.assertEqual(service.search("general", {"query": "resistencia", "domain": "notes"})["results"], [])

    def test_failure_history_is_visible_after_reconciliation(self):
        from unittest.mock import patch
        service, outbox = self.service()
        args = {'title': 'Oro', 'content': TEXT, 'domain': 'markets'}
        service.publish('analyst', args, KW)
        with patch.object(service.client, 'save', side_effect=ValueError('request failed token=sk-' + 'A' * 40)):
            self.assertEqual(service.deliver_pending()['failed'], 1)
        entry = outbox.pending(float('inf'))[0]
        outbox.mark_published(entry['idempotency_key'], 'remote')
        status = service.status('analyst')
        history = status['failure_history'][0]
        self.assertEqual('published', history['state'])
        self.assertEqual('ValueError', history['failure_history'][0]['class'])
        self.assertNotIn('sk-' + 'A' * 40, str(status))
        self.assertEqual([], service.status('writer')['failure_history'])

    def test_status_reports_store_and_counts(self):
        service, _ = self.service()
        service.publish("analyst", {"title": "Oro", "content": TEXT, "domain": "markets"}, KW)
        status = service.status("analyst")
        self.assertEqual(status["store"], "available")
        self.assertEqual(status["outbox"]["pending"], 0)
        self.assertEqual(status["outbox"]["published"], 1)


if __name__ == "__main__":
    unittest.main()
