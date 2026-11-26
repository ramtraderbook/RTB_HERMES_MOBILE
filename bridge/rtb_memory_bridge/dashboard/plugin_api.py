"""Authenticated dashboard routes for the collective memory bridge."""
import json
import os
import sys
from functools import lru_cache
from pathlib import Path

from fastapi import APIRouter, HTTPException, Request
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


@lru_cache(maxsize=1)
def _get_service():
    try:
        path = default_config_path(dict(os.environ))
        with path.open(encoding='utf-8') as file:
            config = load(json.load(file), dict(os.environ))
        profile = config.profiles.get('owner')
        if not isinstance(profile, dict) or '*' not in profile.get('read_domains', []):
            raise ValueError('Owner profile unavailable')
        service = BridgeService(config, Router(config.profiles), Outbox(str(path.parent / 'outbox-owner.sqlite')), EngramClient(config.url, config.token, 5))
        return service, config
    except Exception:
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


class RequestBody(BaseModel):
    confirm: bool = False
    note: str = ''


@router.get('/status')
def status(request: Request):
    _actor(request)
    service, _ = _service()
    return dashboard_api.owner_status(service)


@router.get('/search')
def search(request: Request, q: str = '', domain: str = '', limit: int = 20):
    _actor(request)
    service, _ = _service()
    return dashboard_api.owner_search(service, q, domain, limit)


@router.get('/observations/{id}')
def get(request: Request, id: str):
    _actor(request)
    service, _ = _service()
    return dashboard_api.owner_get(service, id)


@router.post('/observations/{id}/{action}')
def mutate(request: Request, id: str, action: str, body: RequestBody):
    actor = _actor(request)
    service, config = _service()
    return dashboard_api.owner_request(service, config, id, action, actor, body.confirm, body.note)
