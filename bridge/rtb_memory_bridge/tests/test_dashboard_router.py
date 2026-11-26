import importlib.util
import json
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

HAS_FASTAPI = importlib.util.find_spec('fastapi') is not None


@unittest.skipUnless(HAS_FASTAPI, 'fastapi is not installed')
class DashboardRouterTests(unittest.TestCase):
    def test_routes_and_session(self):
        from fastapi import FastAPI, Request
        from fastapi.testclient import TestClient
        from dashboard import plugin_api
        app = FastAPI()
        @app.middleware('http')
        async def session(request: Request, call_next):
            request.state.session = {'user_id': request.headers.get('x-test-user')}
            return await call_next(request)
        app.include_router(plugin_api.router)
        client = TestClient(app)
        config = SimpleNamespace(dashboard_users=['alice'])
        with patch.object(plugin_api, '_get_service', return_value=('service', config)), patch.object(plugin_api.dashboard_api, 'owner_status', return_value={'store': 'available'}) as status, patch.object(plugin_api.dashboard_api, 'owner_search', return_value={'results': []}) as search, patch.object(plugin_api.dashboard_api, 'owner_get', return_value={'status': 'ok'}) as get, patch.object(plugin_api.dashboard_api, 'owner_request', return_value={'status': 'queued'}) as mutate:
            self.assertEqual(client.get('/status').status_code, 401)
            routes = [('get', '/status'), ('get', '/search'), ('get', '/observations/42'), ('post', '/observations/42/archive')]
            for method, url in routes:
                response = getattr(client, method)(url, headers={'x-test-user': 'mallory'}, **({'json': {}} if method == 'post' else {}))
                self.assertEqual(response.status_code, 403)
                self.assertEqual(response.json(), {'status': 'denied', 'reason': 'not an authorized owner'})
            status.assert_not_called()
            search.assert_not_called()
            get.assert_not_called()
            mutate.assert_not_called()
            headers = {'x-test-user': 'alice'}
            self.assertEqual(client.get('/status', headers=headers).json(), {'store': 'available'})
            self.assertEqual(client.get('/search?q=x&domain=d&limit=3', headers=headers).status_code, 200)
            search.assert_called_once_with('service', 'x', 'd', 3)
            self.assertEqual(client.get('/observations/42', headers=headers).status_code, 200)
            self.assertEqual(client.post('/observations/42/archive', headers=headers, json={'confirm': True, 'note': 'why', 'actor': 'mallory'}).status_code, 200)
            mutate.assert_called_once_with('service', config, '42', 'archive', 'alice', True, 'why')

    def test_service_retries_failure_and_reloads_changed_config(self):
        from dashboard import plugin_api
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'config.json'
            path.write_text(json.dumps({'version': 1}), encoding='utf-8')
            config = SimpleNamespace(profiles={'owner': {'read_domains': ['*']}}, url='url', token='token')
            with patch.object(plugin_api, 'default_config_path', return_value=path), patch.object(plugin_api, 'load', side_effect=[ValueError('bad'), config, config]) as load, patch.object(plugin_api, 'Router'), patch.object(plugin_api, 'Outbox') as outbox, patch.object(plugin_api, 'EngramClient'), patch.object(plugin_api, 'BridgeService') as build:
                self.assertEqual(plugin_api._get_service(), (None, None))
                first = plugin_api._get_service()
                self.assertIs(first[1], config)
                self.assertEqual(plugin_api._get_service(), first)
                path.write_text(json.dumps({'version': 222}), encoding='utf-8')
                plugin_api._get_service()
                self.assertEqual(load.call_count, 3)
                self.assertEqual(build.call_count, 2)
                outbox.assert_called_with(str(path.parent / 'bridge-state.sqlite'))
