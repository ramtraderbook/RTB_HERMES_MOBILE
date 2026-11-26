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
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        path = os.path.join(self.temp.name, 'policy.json')
        with open(path, 'w') as f:
            json.dump({'profiles': {'a': {'home_key': 'home-a', 'delegates_to': ['b'], 'max_active': 3}, 'b': {'home_key': 'home-b', 'delegates_to': [], 'max_active': 3}, 'c': {'home_key': 'home-c', 'delegates_to': [], 'max_active': 3}}, 'global_max_active': 10, 'max_hops': 4}, f)
        self.env = {'RTB_ORCH_POLICY_CONFIG': path}

    def hook(self, home='home-a', counter=lambda: ({}, 0)):
        ctx = Context()
        register(ctx, home_key_resolver=lambda: home, env=self.env, active_counter=counter)
        return ctx.hook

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
        hook = self.hook(counter=lambda: ({'b': 3}, 3))
        self.assertEqual(hook('message_agent', {'target': 'b'}), {'action': 'block', 'message': 'Delegation refused: quota'})
        self.assertIsNone(self.hook()('message_agent', {'target': 'b'}))

    def test_fanout_projection_and_deduplication(self):
        with open(self.env['RTB_ORCH_POLICY_CONFIG']) as f:
            raw = json.load(f)
        raw['profiles']['a']['delegates_to'] = ['b', 'c']
        raw['global_max_active'] = 2
        with open(self.env['RTB_ORCH_POLICY_CONFIG'], 'w') as f:
            json.dump(raw, f)
        hook = self.hook(counter=lambda: ({}, 1))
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
        def broken():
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
        def broken():
            raise RuntimeError('must not be called')
        self.assertIsNone(self.hook(counter=broken)('message_agent', {'target': 'b'}))
