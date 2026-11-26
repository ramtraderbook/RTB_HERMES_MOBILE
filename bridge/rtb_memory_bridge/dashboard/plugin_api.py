"""Authenticated dashboard routes for the collective memory bridge."""
import json
import hashlib
import os
import sys
from threading import Lock
from pathlib import Path

from fastapi import APIRouter, HTTPException, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel

# Dashboard plugins can be loaded directly by filename rather than as a package.
# Import the bridge modules package-qualified (rtb_memory_bridge.*) so generic
# names such as `config` never collide with other modules in the Hermes process.
_plugins_root = str(Path(__file__).resolve().parent.parent.parent)
if _plugins_root not in sys.path:
    sys.path.insert(0, _plugins_root)
from rtb_memory_bridge import dashboard_api
from rtb_memory_bridge.acl import Router
from rtb_memory_bridge.config import default_config_path, load
from rtb_memory_bridge.engram_client import EngramClient
from rtb_memory_bridge.outbox import Outbox
from rtb_memory_bridge.service import BridgeService

router = APIRouter()


_cache_lock = Lock()
_cache_key = None
_cache_value = None


def _get_service():
    global _cache_key, _cache_value
    with _cache_lock:
        try:
            path = default_config_path(dict(os.environ))
            stat = path.stat()
            with path.open(encoding='utf-8') as file:
                raw = json.load(file)
            env = dict(os.environ)
            store = raw.get('store', {})
            if 'token_file' in store:
                token_stat = Path(store['token_file']).stat()
                source = ('file', store['token_file'], token_stat.st_mtime_ns, token_stat.st_size)
            elif 'token_env' in store:
                token = env.get(store['token_env'], '')
                source = ('env', store['token_env'], hashlib.sha256(token.encode('utf-8')).digest())
            else:
                source = None
            key = (path, stat.st_mtime_ns, stat.st_size, source)
            if key == _cache_key:
                return _cache_value
            config = load(raw, env)
            profile = config.profiles.get('owner')
            if not isinstance(profile, dict) or '*' not in profile.get('read_domains', []):
                raise ValueError('Owner profile unavailable')
            service = BridgeService(config, Router(config.profiles), Outbox(str(path.parent / 'bridge-state.sqlite')), EngramClient(config.url, config.token, 5))
            _cache_key, _cache_value = key, (service, config)
            return _cache_value
        except Exception:
            _cache_key, _cache_value = None, None
            return None, None

def _actor(request):
    session = getattr(request.state, 'session', None)
    actor = session.get('user_id') if isinstance(session, dict) else getattr(session, 'user_id', None)
    if not isinstance(actor, str) or not actor.strip():
        raise HTTPException(status_code=401, detail='Authentication required')
    return actor


def _service():
    service, config = _get_service()
    if service is None:
        raise HTTPException(status_code=503, detail='Memory bridge unavailable')
    return service, config


def _authorized(request):
    actor = _actor(request)
    service, config = _service()
    if actor not in config.dashboard_users:
        return actor, service, config, JSONResponse(status_code=403, content={'status': 'denied', 'reason': 'not an authorized owner'})
    return actor, service, config, None


class RequestBody(BaseModel):
    confirm: bool = False
    note: str = ''


@router.get('/status')
def status(request: Request):
    _, service, _, denial = _authorized(request)
    if denial:
        return denial
    return dashboard_api.owner_status(service)


@router.get('/search')
def search(request: Request, q: str = '', domain: str = '', limit: int = 20):
    _, service, _, denial = _authorized(request)
    if denial:
        return denial
    return dashboard_api.owner_search(service, q, domain, limit)


@router.get('/observations/{id}')
def get(request: Request, id: str):
    _, service, _, denial = _authorized(request)
    if denial:
        return denial
    if dashboard_api._id(id) is None:
        return JSONResponse(status_code=400, content={'status': 'denied', 'reason': 'invalid id'})
    return dashboard_api.owner_get(service, id)


@router.post('/observations/{id}/{action}')
def mutate(request: Request, id: str, action: str, body: RequestBody):
    actor, service, config, denial = _authorized(request)
    if denial:
        return denial
    if dashboard_api._id(id) is None:
        return JSONResponse(status_code=400, content={'status': 'denied', 'reason': 'invalid id'})
    return dashboard_api.owner_request(service, config, id, action, actor, body.confirm, body.note)
