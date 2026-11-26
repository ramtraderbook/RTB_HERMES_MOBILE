import json
import os
import tempfile
import unittest

from __init__ import register


class Context:
    def register_hook(self, name, callback):
        self.hook = callback


class RegisterTests(unittest.TestCase):
    def setUp(self):
        # Without an injected resolver, use the hook's fail-closed fallback even
        # where Hermes is importable (its live roster is not test data).
        import targets
        from unittest.mock import patch
        patcher = patch.object(targets, '_load_hermes_resolver', return_value=None)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        path = os.path.join(self.temp.name, 'policy.json')
        with open(path, 'w') as f:
            json.dump({'profiles': {'a': {'home_key': 'home-a', 'delegates_to': ['b'], 'max_active': 3}, 'b': {'home_key': 'home-b', 'delegates_to': [], 'max_active': 3}, 'c': {'home_key': 'home-c', 'delegates_to': [], 'max_active': 3}}, 'global_max_active': 10}, f)
        self.env = {'RTB_ORCH_POLICY_CONFIG': path}

    def hook(self, home='home-a', counter=lambda board=None: ({}, 0), resolver=None):
        ctx = Context()
        register(ctx, home_key_resolver=lambda: home, env=self.env, active_counter=counter, hermes_resolver=resolver)
        return ctx.hook

    def test_message_resolver_routes_and_cancel(self):
        def resolver(target):
            return {'friendly': [('local', 'b')], 'peer': [('peer', 'b')],
                    'b,b': [('local', 'b'), ('local', 'b')],
                    'b@remote': [('relay', 'b@remote')]}[target]
        hook = self.hook(resolver=resolver)
        self.assertIsNone(hook('message_agent', {'target': 'friendly'}))
        self.assertIsNone(hook('message_agent', {'target': 'b,b'}))
        self.assertEqual(hook('message_agent', {'target': 'peer'})['action'], 'block')
        self.assertEqual(hook('message_agent', {'target': 'b@remote'})['action'], 'block')
        self.assertIsNone(hook('message_agent', {'cancel': 'receipt'}))

    def test_fallback_rejects_comma_and_unknown(self):
        from unittest.mock import patch
        with patch('targets._load_hermes_resolver', return_value=None):
            hook = self.hook()
            self.assertIsNone(hook('message_agent', {'target': 'b'}))
            self.assertEqual(hook('message_agent', {'target': 'b,b'})['action'], 'block')
            self.assertEqual(hook('message_agent', {'target': 'missing'})['action'], 'block')

    def test_fallback_hermes_and_comma_name(self):
        from unittest.mock import patch
        with open(self.env['RTB_ORCH_POLICY_CONFIG']) as f:
            raw = json.load(f)
        raw['profiles']['default'] = {'home_key': 'home-default', 'delegates_to': [], 'max_active': 3}
        raw['profiles']['a']['delegates_to'].append('default')
        with open(self.env['RTB_ORCH_POLICY_CONFIG'], 'w') as f:
            json.dump(raw, f)
        with patch('targets._load_hermes_resolver', return_value=None):
            hook = self.hook()
            self.assertIsNone(hook('message_agent', {'target': 'hermes'}))
            self.assertEqual(hook('message_agent', {'target': 'QA, Release'})['action'], 'block')

    def test_empty_pieces_from_hermes(self):
        hook = self.hook(resolver=lambda raw: [('local', 'b')] if raw == 'b,,' else [])
        self.assertIsNone(hook('message_agent', {'target': 'b,,'}))

    def test_delegate_actions_and_routes(self):
        hook = self.hook()
        for action in ('list', 'steer', 'stop'):
            self.assertIsNone(hook('delegate_task', {'action': action}))
        self.assertIsNone(hook('delegate_task', {'tasks': [{'goal': 'own'}]}))
        self.assertIsNone(hook('delegate_task', {'tasks': [{'profile': 'b'}]}))
        for action in ('spawn', 'continue'):
            self.assertEqual(hook('delegate_task', {'action': action, 'target': 'b', 'tasks': [{'profile': 'c'}]})['action'], 'block')

    def test_delegate_batch_forbidden_and_malformed(self):
        hook = self.hook()
        for tasks in ([{'profile': 'b'}, {'profile': 'c'}], [{'profile': {'name': 'b'}}], [{'profile': None}]):
            self.assertEqual(hook('delegate_task', {'tasks': tasks})['action'], 'block')
        self.assertIsNone(hook('delegate_task', {'tasks': [{'profile': 'b'}, {'goal': 'own'}]}))

    def test_delegate_route_quota(self):
        hook = self.hook(counter=lambda board=None: ({'b': 3}, 3))
        self.assertEqual(hook('delegate_task', {'tasks': [{'profile': 'b'}]}),
                         {'action': 'block', 'message': 'Delegation refused: quota'})

    def test_request_changes_allowed_only_for_wildcard_callers(self):
        path = self.env['RTB_ORCH_POLICY_CONFIG']
        with open(path, 'w') as f:
            json.dump({'profiles': {'a': {'home_key': 'home-a', 'delegates_to': ['*']}, 'b': {'home_key': 'home-b', 'delegates_to': ['c']}, 'c': {'home_key': 'home-c', 'delegates_to': []}}}, f)
        self.assertIsNone(self.hook(home='home-a')('kanban_request_changes', {'task_id': 't'}))
        self.assertEqual(self.hook(home='home-b')('kanban_request_changes', {'task_id': 't'})['action'], 'block')

    def test_implicit_review_and_reverse_handoff_are_blocked(self):
        hook = self.hook()
        self.assertEqual(hook('kanban_request_review', {'task_id': 't'})['action'], 'block')
        self.assertEqual(hook('kanban_request_changes', {'task_id': 't'})['action'], 'block')

    def test_kanban_review_and_unblock_policy(self):
        calls = []
        ctx = Context()
        register(ctx, home_key_resolver=lambda: 'home-a', env=self.env,
                 active_counter=lambda board=None: ({}, 0), task_assignee_lookup=lambda task, board: calls.append((task, board)) or 'B')
        self.assertIsNone(ctx.hook('kanban_unblock', {'task_id': 't1', 'board': 'team'}))
        self.assertEqual(calls, [('t1', 'team')])
        self.assertIsNone(ctx.hook('kanban_request_review', {'reviewer': 'B'}))
        self.assertEqual(ctx.hook('kanban_request_review', {'reviewer': 'c'})['action'], 'block')
        ctx2 = Context()
        register(ctx2, home_key_resolver=lambda: 'home-a', env=self.env,
                 active_counter=lambda board=None: ({'b': 3}, 3), task_assignee_lookup=lambda task, board: 'b')
        self.assertEqual(ctx2.hook('kanban_unblock', {'task_id': 't1'})['message'], 'Delegation refused: quota')
        # A card in review occupies no quota: review hand-offs check the map only.
        self.assertIsNone(ctx2.hook('kanban_request_review', {'reviewer': 'b'}))
        ctx3 = Context()
        def broken(task, board):
            raise RuntimeError('lookup failure')
        register(ctx3, home_key_resolver=lambda: 'home-a', env=self.env, active_counter=lambda board=None: ({}, 0), task_assignee_lookup=broken)
        self.assertEqual(ctx3.hook('kanban_unblock', {'task_id': 't1'})['action'], 'block')

    def test_unblock_counted_card_at_quota(self):
        ctx = Context()
        register(ctx, home_key_resolver=lambda: 'home-a', env=self.env,
                 active_counter=lambda board=None: ({'b': 3}, 3),
                 task_assignee_lookup=lambda task, board: ('b', 'blocked'))
        self.assertIsNone(ctx.hook('kanban_unblock', {'task_id': 't1'}))

    def test_unblock_and_batches_keep_hard_limits(self):
        path = self.env['RTB_ORCH_POLICY_CONFIG']
        with open(path, 'w') as f:
            json.dump({'profiles': {'a': {'home_key': 'home-a', 'delegates_to': ['b', 'c']}, 'b': {'home_key': 'home-b', 'delegates_to': [], 'max_active': 0}, 'c': {'home_key': 'home-c', 'delegates_to': [], 'max_active': 2}}}, f)
        ctx = Context()
        register(ctx, home_key_resolver=lambda: 'home-a', env=self.env,
                 active_counter=lambda board=None: ({'c': 1}, 1),
                 task_assignee_lookup=lambda task, board: ('b', 'blocked'))
        # 0 stays a hard block even for a card that is already counted.
        self.assertEqual(ctx.hook('kanban_unblock', {'task_id': 't1'})['action'], 'block')
        # A batch charges every task: c has 1 active, cap 2, so two more is too many.
        self.assertIsNone(ctx.hook('delegate_task', {'tasks': [{'profile': 'c', 'goal': '1'}]}))
        self.assertEqual(ctx.hook('delegate_task', {'tasks': [{'profile': 'c', 'goal': '1'}, {'profile': 'c', 'goal': '2'}]})['action'], 'block')

    def test_review_without_reviewer(self):
        hook = self.hook()
        self.assertEqual(hook('kanban_request_review', {})['action'], 'block')
        self.assertEqual(hook('kanban_request_review', {'reviewer': ''})['action'], 'block')

    def test_default_unblock_lookup_readonly(self):
        import sqlite3
        import sys
        import types
        from unittest.mock import patch
        db = os.path.join(self.temp.name, 'board.db')
        missing = os.path.join(self.temp.name, 'missing.db')
        from contextlib import closing
        with closing(sqlite3.connect(db)) as conn:
            conn.execute('CREATE TABLE tasks (id TEXT, assignee TEXT, status TEXT)')
            conn.execute('INSERT INTO tasks VALUES (?, ?, ?)', ('t1', 'b', 'blocked'))
            conn.commit()
        module = types.ModuleType('hermes_cli.kanban_db')
        module.kanban_db_path = lambda board: missing if board == 'missing' else db
        package = types.ModuleType('hermes_cli')
        package.__path__ = []
        with patch.dict(sys.modules, {'hermes_cli': package, 'hermes_cli.kanban_db': module}):
            hook = self.hook()
            self.assertIsNone(hook('kanban_unblock', {'task_id': 't1'}))
            self.assertEqual(hook('kanban_unblock', {'task_id': 'absent'})['action'], 'block')
            self.assertEqual(hook('kanban_unblock', {'task_id': 't1', 'board': 'missing'})['action'], 'block')
            self.assertFalse(os.path.exists(missing))

    def test_counter_receives_board(self):
        calls = []
        hook = self.hook(counter=lambda board: (calls.append(board) or {}, 0))
        self.assertIsNone(hook('kanban_create', {'assignee': 'b', 'board': 'team'}))
        self.assertEqual(calls, ['team'])

    def test_corrupt_board_denies_quota(self):
        import sys
        import types
        from pathlib import Path
        from unittest.mock import patch
        root = Path(self.temp.name)
        db = root / 'kanban.db'
        db.write_text('corrupt')
        module = types.ModuleType('hermes_cli.kanban_db')
        module.kanban_db_path = lambda board: db
        module.boards_root = lambda: root / 'boards'
        package = types.ModuleType('hermes_cli'); package.__path__ = []
        ctx = Context()
        with patch.dict(sys.modules, {'hermes_cli': package, 'hermes_cli.kanban_db': module}):
            register(ctx, home_key_resolver=lambda: 'home-a', env=self.env)
            self.assertEqual(ctx.hook('kanban_create', {'assignee': 'b', 'board': 'team'}),
                             {'action': 'block', 'message': 'Delegation refused: quota unavailable'})

    def test_allowed(self):
        self.assertIsNone(self.hook()('message_agent', {'target': 'b'}))

    def test_mixed_case_profiles_and_counts(self):
        with open(self.env['RTB_ORCH_POLICY_CONFIG']) as f:
            raw = json.load(f)
        raw['profiles']['A'] = raw['profiles'].pop('a')
        raw['profiles']['B'] = raw['profiles'].pop('b')
        raw['profiles']['A']['delegates_to'] = ['B']
        with open(self.env['RTB_ORCH_POLICY_CONFIG'], 'w') as f:
            json.dump(raw, f)
        hook = self.hook(counter=lambda board=None: ({'b': 3}, 3))
        self.assertEqual(hook('message_agent', {'target': 'b'}), {'action': 'block', 'message': 'Delegation refused: quota'})
        self.assertIsNone(self.hook()('message_agent', {'target': 'b'}))

    def test_fanout_projection_and_deduplication(self):
        with open(self.env['RTB_ORCH_POLICY_CONFIG']) as f:
            raw = json.load(f)
        raw['profiles']['a']['delegates_to'] = ['b', 'c']
        raw['global_max_active'] = 2
        with open(self.env['RTB_ORCH_POLICY_CONFIG'], 'w') as f:
            json.dump(raw, f)
        hook = self.hook(counter=lambda board=None: ({}, 1), resolver=lambda raw: [('local', x.lower()) for x in raw.split(',')])
        self.assertEqual(hook('message_agent', {'target': 'b,c'}), {'action': 'block', 'message': 'Delegation refused: quota'})
        self.assertIsNone(hook('message_agent', {'target': 'b,B'}))

    def test_denied(self):
        self.assertEqual(self.hook()('message_agent', {'target': 'c'})['action'], 'block')

    def test_fanout(self):
        self.assertEqual(self.hook()('message_agent', {'target': 'b,c'})['action'], 'block')

    def test_unknown_caller(self):
        self.assertEqual(self.hook('unknown')('message_agent', {'target': 'b'})['action'], 'block')

    def test_other_tool_untouched(self):
        self.assertIsNone(self.hook()('read_file', {}))

    def test_counter_exception(self):
        def broken(board=None):
            raise RuntimeError('broken')
        hook = self.hook(counter=broken)
        self.assertEqual(hook('message_agent', {'target': 'b'}), {'action': 'block', 'message': 'Delegation refused: quota unavailable'})
        self.assertIsNone(hook('read_file', {}))

    def test_counter_skipped_without_limits(self):
        with open(self.env['RTB_ORCH_POLICY_CONFIG']) as f:
            raw = json.load(f)
        raw['global_max_active'] = None
        for profile in raw['profiles'].values():
            profile['max_active'] = None
        with open(self.env['RTB_ORCH_POLICY_CONFIG'], 'w') as f:
            json.dump(raw, f)
        def broken(board=None):
            raise RuntimeError('must not be called')
        self.assertIsNone(self.hook(counter=broken)('message_agent', {'target': 'b'}))

    def _rewrite(self, data):
        path = self.env['RTB_ORCH_POLICY_CONFIG']
        before = os.stat(path).st_mtime_ns
        with open(path, 'w') as f:
            json.dump(data, f)
        os.utime(path, ns=(before + 10**9, before + 10**9))

    def test_policy_reloads_when_the_file_changes(self):
        hook = self.hook()
        self.assertIsNotNone(hook('message_agent', {'target': 'c'}))
        self._rewrite({'profiles': {'a': {'home_key': 'home-a', 'delegates_to': ['b', 'c']}, 'b': {'home_key': 'home-b', 'delegates_to': []}, 'c': {'home_key': 'home-c', 'delegates_to': []}}})
        self.assertIsNone(hook('message_agent', {'target': 'c'}))

    def test_changed_invalid_policy_blocks_instead_of_keeping_the_old_one(self):
        hook = self.hook()
        self.assertIsNone(hook('message_agent', {'target': 'b'}))
        self._rewrite({'profiles': {}, 'max_hops': 4})
        self.assertEqual(hook('message_agent', {'target': 'b'})['action'], 'block')
        self.assertIsNone(hook('web_search', {'query': 'x'}))

    def test_caller_identity_never_comes_from_args(self):
        hook = self.hook(home='home-b')
        self.assertIsNotNone(hook('message_agent', {'target': 'c', 'caller': 'a', 'profile': 'a'}))

    def test_unassigned_kanban_card_is_not_a_delegation(self):
        hook = self.hook(home='home-b')
        self.assertIsNone(hook('kanban_create', {'title': 't'}))
        self.assertEqual(hook('kanban_create', {'title': 't', 'assignee': 'c'})['action'], 'block')

    def test_delegate_task_null_action_and_tasks(self):
        hook = self.hook()
        self.assertIsNone(hook('delegate_task', {'action': None, 'tasks': [{'goal': 'x'}]}))
        self.assertIsNone(hook('delegate_task', {'action': 'continue', 'subagent_id': 's1', 'tasks': None}))
        self.assertEqual(hook('delegate_task', {'action': None, 'tasks': [{'profile': 'c', 'goal': 'x'}]})['action'], 'block')
