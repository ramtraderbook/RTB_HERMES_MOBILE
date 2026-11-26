"""Framework-independent dashboard operations for the owner profile."""
import json
from pathlib import Path

try:
    from .service import UNAVAILABLE
except ImportError:
    from service import UNAVAILABLE


def _owner(service):
    profile = service.config.profiles.get('owner')
    return isinstance(profile, dict) and '*' in profile.get('read_domains', [])


def _denied():
    return {'status': 'denied'}


def owner_status(service):
    if not _owner(service):
        return _denied()
    result = dict(service.status('owner'))
    if result.get('store') == 'unavailable':
        result['message'] = UNAVAILABLE
    return result


def owner_search(service, query, domain, limit):
    if not _owner(service):
        return _denied()
    result = dict(service.search('owner', {'query': query, 'domain': domain, 'limit': limit}))
    if 'results' in result:
        hits = []
        for hit in result['results']:
            hit = dict(hit)
            parts = str(hit.get('topic_key') or '').split('/')
            hit['domain'] = parts[1] if len(parts) == 3 and parts[0] == 'rtb' else None
            hits.append(hit)
        result['results'] = hits
    return result


def owner_get(service, id):
    if not _owner(service):
        return _denied()
    result = dict(service.get('owner', {'id': id}))
    if result.get('status') == 'ok':
        content = result.get('observation', {}).get('content') or ''
        provenance = {}
        lines = [line for line in content.splitlines() if line.startswith('rtb-provenance: ')]
        if lines:
            try:
                parsed = json.loads(lines[-1][len('rtb-provenance: '):])
                if isinstance(parsed, dict):
                    provenance = {key: parsed[key] for key in ('profile', 'domain', 'session', 'conversation', 'claimed_source') if key in parsed}
            except ValueError:
                pass
        result['provenance'] = provenance
    return result


def owner_request(service, config, id, action, actor, confirm, note):
    if (not _owner(service) or not isinstance(actor, str) or not actor.strip()
            or actor not in config.dashboard_users
            or action not in ('archive', 'dispute', 'correct', 'request_deletion')
            or (action in ('archive', 'request_deletion') and confirm is not True)):
        return _denied()
    entry = {'time': service.clock(), 'actor': actor, 'action': action, 'id': id, 'note': note}
    path = Path(service.outbox.db_path).with_suffix('.audit.jsonl')
    with path.open('a', encoding='utf-8') as file:
        file.write(json.dumps(entry, ensure_ascii=False) + '\n')
    return {'status': 'queued'}
