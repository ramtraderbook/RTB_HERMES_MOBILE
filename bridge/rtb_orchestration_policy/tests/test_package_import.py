import importlib
import json
import os
import sys
import tempfile
import types
import unittest
from pathlib import Path
from unittest.mock import patch


class PackageImportTests(unittest.TestCase):
    def test_package_and_hook(self):
        parent = str(Path(__file__).resolve().parents[2])
        with patch.object(sys, 'path', [parent] + sys.path):
            plugin = importlib.import_module('rtb_orchestration_policy')
        self.assertTrue(callable(plugin.register))
        self.assertEqual(plugin.resolve_message_targets.__module__, 'rtb_orchestration_policy.targets')
        class Context:
            def register_hook(self, name, callback):
                self.hook = callback
        with tempfile.TemporaryDirectory() as tmp:
            ctx = Context()
            path = Path(tmp) / 'orchestration.json'
            plugin.register(ctx, home_key_resolver=lambda: r'c:\users\x\h', env={'RTB_ORCH_POLICY_CONFIG': str(path)}, active_counter=lambda board: ({}, 0))
            for tool in ('message_agent', 'kanban_create', 'delegate_task', 'kanban_unblock', 'kanban_request_review'):
                self.assertEqual(ctx.hook(tool, {})['action'], 'block')
            self.assertIsNone(ctx.hook('read_file', {}))
            path.write_text(json.dumps({'profiles': {'a': {'home_key': r'C:\Users\X\H', 'delegates_to': ['b']}, 'b': {'home_key': 'other', 'delegates_to': []}}}))
            with patch('os.path.normcase', side_effect=lambda p: str(p).lower()):
                self.assertIsNone(ctx.hook('kanban_create', {'assignee': 'b'}))

    def test_injected_home_used_for_message_resolution(self):
        from __init__ import register
        class Context:
            def register_hook(self, name, callback): self.hook = callback
        tools = types.ModuleType('tools'); tools.__path__ = []
        coord = types.ModuleType('tools.bot_mode_dm_coordination')
        coord.split_targets = lambda raw, sender: [raw]
        coord._destination = lambda name, sender: ('local', 'b') if str(sender.root) == 'injected' else ('local', 'c')
        probe = types.ModuleType('tools.bot_mode_probe')
        probe._hermes_root = lambda home: home
        probe._roster = lambda root: []
        probe._peers = lambda root: []
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'policy.json'
            path.write_text(json.dumps({'profiles': {'a': {'home_key': 'injected', 'delegates_to': ['b']}, 'b': {'home_key': 'b', 'delegates_to': []}}}))
            ctx = Context()
            with patch.dict(sys.modules, {'tools': tools, 'tools.bot_mode_dm_coordination': coord, 'tools.bot_mode_probe': probe}):
                register(ctx, home_key_resolver=lambda: 'injected', env={'RTB_ORCH_POLICY_CONFIG': str(path)}, active_counter=lambda board: ({}, 0))
                self.assertIsNone(ctx.hook('message_agent', {'target': 'friendly'}))

    def test_resolved_board_paths_are_counted_once(self):
        from kanban_counter import active_counts
        package = types.ModuleType('hermes_cli'); package.__path__ = []
        module = types.ModuleType('hermes_cli.kanban_db')
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / 'sub').mkdir()
            module.kanban_db_path = lambda board: root / 'board.db' if board == 'default' else root / 'sub' / '..' / 'board.db'
            module.boards_root = lambda: root / 'missing'
            with patch.dict(sys.modules, {'hermes_cli': package, 'hermes_cli.kanban_db': module}), patch('kanban_counter.count_path', return_value=({'b': 1}, 1)):
                self.assertEqual(active_counts('other'), ({'b': 1}, 1))
