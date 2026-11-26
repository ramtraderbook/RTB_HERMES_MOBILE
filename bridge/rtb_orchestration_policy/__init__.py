"""Hermes delegation policy hook."""
import json
import logging
import os

try:
    from .config import default_config_path, load
    from .policy import Policy, resolve_target
    from .kanban_counter import active_counts, task_assignee
    from .targets import resolve_message_targets
except ImportError:
    from config import default_config_path, load
    from policy import Policy, resolve_target
    from kanban_counter import active_counts, task_assignee
    from targets import resolve_message_targets

logger = logging.getLogger(__name__)


def register(ctx, *, home_key_resolver=None, env=None, active_counter=None, hermes_resolver=None, task_assignee_lookup=None):
    caller = None
    policy = None
    try:
        if home_key_resolver is None:
            from hermes_constants import hermes_home_key
            home_key_resolver = hermes_home_key
        with default_config_path(os.environ if env is None else env).open(encoding='utf-8') as source:
            config = load(json.load(source))
        home = os.path.normcase(home_key_resolver())
        matches = [name for name, profile in config.profiles.items() if profile['home_key'] == home]
        caller = matches[0] if len(matches) == 1 else None
        policy = Policy(config)
    except Exception:
        logger.exception('Orchestration policy initialization failed')
    counter = active_counter if active_counter is not None else active_counts

    def hook(tool_name, args, **kwargs):
        if tool_name not in ('message_agent', 'kanban_create', 'delegate_task', 'kanban_unblock', 'kanban_request_review'):
            return None
        try:
            if policy is None or caller is None:
                raise ValueError('unknown caller or invalid policy')
            if tool_name == 'message_agent':
                targets = resolve_message_targets(args, policy.config.profiles, hermes_resolver)
                if not targets:
                    return None
            elif tool_name == 'kanban_create':
                targets = [args.get('assignee')]
            elif tool_name == 'kanban_request_review':
                if not args.get('reviewer'):
                    return None
                targets = [args.get('reviewer')]
            elif tool_name == 'kanban_unblock':
                lookup = task_assignee_lookup if task_assignee_lookup is not None else task_assignee
                targets = [lookup(args.get('task_id'), args.get('board'))]
            else:
                action = args.get('action', 'spawn')
                if action in ('list', 'steer', 'stop'):
                    return None
                if action not in ('spawn', 'continue'):
                    raise ValueError('unknown action')
                tasks = args.get('tasks', [])
                if not isinstance(tasks, list) or any(not isinstance(task, dict) for task in tasks):
                    raise ValueError('invalid tasks')
                targets = [task['profile'] for task in tasks if 'profile' in task]
                if not targets:
                    return None
            limits_configured = policy.config.global_max_active is not None or any(p['max_active'] is not None for p in policy.config.profiles.values())
            if limits_configured:
                try:
                    counts, total = counter(args.get('board'))
                    normalized = {}
                    for name, count in counts.items():
                        key = name.lower()
                        normalized[key] = normalized.get(key, 0) + count
                    counts = normalized
                except Exception as exc:
                    raise ValueError('quota unavailable') from exc
            else:
                counts, total = {}, 0
            seen = set()
            for raw in targets:
                target = resolve_target(raw, policy.config.profiles, {})
                if target in seen:
                    continue
                decision = policy.authorize(caller, target, counts, total)
                if not decision.allowed:
                    raise ValueError(decision.reason)
                seen.add(target)
                counts[target] = counts.get(target, 0) + 1
                total += 1
        except Exception as exc:
            logger.warning('Delegation refused: %s', exc)
            return {'action': 'block', 'message': 'Delegation refused: ' + str(exc)}
        return None

    ctx.register_hook('pre_tool_call', hook)
