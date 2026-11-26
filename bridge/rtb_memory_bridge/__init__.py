"""Hermes tool registration for the collective memory bridge."""
import json
import os
from pathlib import Path

try:  # loaded by Hermes as the package rtb_memory_bridge
    from .acl import Router
    from .config import default_config_path, load
    from .engram_client import EngramClient
    from .outbox import Outbox
    from .service import BridgeService, UNAVAILABLE
except ImportError:  # unit tests run with the plugin directory on sys.path
    from acl import Router
    from config import default_config_path, load
    from engram_client import EngramClient
    from outbox import Outbox
    from service import BridgeService, UNAVAILABLE


def _home_key():
    from hermes_constants import hermes_home_key
    return hermes_home_key()


_FIELDS = {
    'memory_publish': {'title': 'string', 'content': 'string', 'domain': 'string', 'private': 'boolean', 'source': 'string'},
    'memory_search': {'query': 'string', 'domain': 'string', 'limit': 'integer'},
    'memory_get': {'id': 'string'},
    'memory_status': {},
}


def register(ctx, *, home_key_resolver=None, env=None, config_loader=None):
    environment = dict(os.environ) if env is None else env
    service = None
    principal = None
    reason = 'config'
    try:
        path = default_config_path(environment)
        with path.open(encoding='utf-8') as file:
            config = (config_loader or load)(json.load(file), environment)
        reason = 'identity'
        key = (home_key_resolver or _home_key)()
        matches = [name for name, profile in config.profiles.items() if key and profile.get('home_key') == key]
        if len(matches) != 1:
            raise ValueError('Unmapped identity')
        principal = matches[0]
        if not isinstance(principal, str) or not principal or any(c in principal for c in '/\\:') or principal in ('.', '..'):
            raise ValueError('Invalid identity')
        reason = 'config'
        service = BridgeService(config, Router(config.profiles), Outbox(str(path.parent / 'bridge-state.sqlite')), EngramClient(config.url, config.token, 5))
    except Exception:
        service = None

    def handler_for(name):
        def handler(args, **kwargs):
            if service is None:
                return json.dumps({'status': 'unavailable', 'message': UNAVAILABLE, 'reason': reason})
            try:
                if name == 'memory_publish':
                    result = service.publish(principal, args, kwargs)
                    if result.get('status') == 'queued':
                        try:
                            service.deliver_pending()
                        except Exception:
                            pass
                elif name == 'memory_status':
                    result = service.status(principal)
                else:
                    result = getattr(service, name.removeprefix('memory_'))(principal, args)
                return json.dumps(result)
            except Exception:
                return json.dumps({'status': 'error', 'message': 'Memory bridge operation failed'})
        return handler

    for name, fields in _FIELDS.items():
        schema = {'description': name.replace('_', ' '), 'parameters': {'type': 'object', 'properties': {field: {'type': kind} for field, kind in fields.items()}}}
        ctx.register_tool(name, 'rtb_memory', schema, handler_for(name))
