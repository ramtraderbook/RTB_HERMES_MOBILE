"""Resolve DM destinations using the same routing order as Hermes."""
from pathlib import Path
from types import SimpleNamespace


def _load_hermes_resolver(home_key_resolver):
    try:
        from tools.bot_mode_dm_coordination import split_targets, _destination
        from tools.bot_mode_probe import _hermes_root, _roster, _peers
    except ImportError:
        return None

    def resolve(raw):
        root = _hermes_root(Path(home_key_resolver()))
        sender = SimpleNamespace(root=root, roster_homes=dict(_roster(root)), peers=_peers(root))
        return [_destination(name, sender) for name in split_targets(raw, sender)]
    return resolve


def resolve_message_targets(args, profiles, hermes_resolver=None, home_key_resolver=None):
    cancel = args.get('cancel')
    if isinstance(cancel, str) and cancel.strip():
        return []
    raw = args.get('target')
    if not isinstance(raw, str) or not raw.strip():
        raise ValueError('unknown profile')
    resolver = hermes_resolver if hermes_resolver is not None else _load_hermes_resolver(home_key_resolver)
    if resolver is None:
        if ',' in raw:
            raise ValueError('unknown profile')
        name = raw.strip().lstrip('@').lower()
        if name == 'hermes':
            name = 'default'
        destinations = [('local', name)]
    else:
        destinations = resolver(raw)
    result = []
    for kind, name in destinations:
        if kind != 'local' or not isinstance(name, str) or name.lower() not in profiles:
            raise ValueError('unknown profile')
        name = name.lower()
        if name not in result:
            result.append(name)
    if not result:
        raise ValueError('unknown profile')
    return result
