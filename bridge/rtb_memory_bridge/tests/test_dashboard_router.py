import importlib.util
import unittest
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
        with patch.object(plugin_api, '_get_service', return_value=('service', 'config')), patch.object(plugin_api.dashboard_api, 'owner_status', return_value={'store': 'available'}) as status, patch.object(plugin_api.dashboard_api, 'owner_search', return_value={'results': []}) as search, patch.object(plugin_api.dashboard_api, 'owner_get', return_value={'status': 'ok'}) as get, patch.object(plugin_api.dashboard_api, 'owner_request', return_value={'status': 'queued'}) as mutate:
            self.assertEqual(client.get('/status').status_code, 401)
            headers = {'x-test-user': 'alice'}
            self.assertEqual(client.get('/status', headers=headers).json(), {'store': 'available'})
            status.assert_called_once_with('service')
            self.assertEqual(client.get('/search?q=x&domain=d&limit=3', headers=headers).status_code, 200)
            search.assert_called_once_with('service', 'x', 'd', 3)
            self.assertEqual(client.get('/observations/42', headers=headers).status_code, 200)
            get.assert_called_once_with('service', '42')
            self.assertEqual(client.post('/observations/42/archive', headers=headers, json={'confirm': True, 'note': 'why', 'actor': 'mallory'}).status_code, 200)
            mutate.assert_called_once_with('service', 'config', '42', 'archive', 'alice', True, 'why')
