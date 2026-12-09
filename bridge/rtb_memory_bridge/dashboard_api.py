"""Framework-independent dashboard operations for the owner profile."""
import json

try:
    from .service import UNAVAILABLE
    from .publication_filter import check
except ImportError:
    from service import UNAVAILABLE
    from publication_filter import check


def _id(value):
    if isinstance(value, bool) or not (isinstance(value, int) or isinstance(value, str) and value.isascii() and value.isdigit()):
        return None
    try:
        number = int(value)
        return number if 0 < number <= 9223372036854775807 else None
    except ValueError:
        return None


def _owner(service):
    profile = service.config.profiles.get('owner')
    return isinstance(profile, dict) and '*' in profile.get('read_domains', [])


def _denied(reason='not authorized'):
    return {'status': 'denied', 'reason': reason}


def owner_status(service):
    if not _owner(service):
        return _denied()
    result = dict(service.status('owner'))
    result['outbox_all'] = service.outbox.status()
    result['outbox_by_profile'] = service.outbox.status_by_profile()
    result['failure_history'] = service.outbox.failure_history()
    if result.get('store') == 'unavailable':
        result['message'] = UNAVAILABLE
    return result


def owner_search(service, query, domain, limit, include_archived=False):
    if not _owner(service):
        return _denied()
    result = dict(service.search('owner', {'query': query, 'domain': domain, 'limit': limit}))
    if 'results' in result:
        hits = []
        states = service.outbox.lifecycle([value for hit in result['results'] if (value := _id(hit.get('id'))) is not None])
        for hit in result['results']:
            hit = dict(hit)
            hit['lifecycle'] = states.get(_id(hit.get('id')))
            if hit['lifecycle'] == 'archived' and not include_archived:
                continue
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
        observation = dict(result.get('observation', {}))
        observation_id = _id(observation.get('id'))
        observation['lifecycle'] = service.outbox.lifecycle([observation_id]).get(observation_id) if observation_id is not None else None
        result['observation'] = observation
        content = observation.get('content') or ''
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
    observation_id = _id(id)
    if observation_id is None:
        return _denied('invalid id')
    if not isinstance(note, str):
        return _denied('invalid note')
    try:
        result = check('', note, max_bytes=1000)
    except UnicodeEncodeError:
        return _denied('invalid note')
    reasons = [reason for reason in result.reasons if reason not in ('Empty content', 'Trivial content')]
    if reasons:
        return _denied(reasons[0])
    state = {'archive': 'archived', 'dispute': 'disputed', 'correct': 'corrected', 'request_deletion': 'deletion_requested'}[action]
    service.outbox.set_lifecycle(observation_id, state, actor, note)
    return {'status': 'queued'}
