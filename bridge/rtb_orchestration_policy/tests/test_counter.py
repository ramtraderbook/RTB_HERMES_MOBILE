from contextlib import closing
import os
import sqlite3
import tempfile
import unittest

from config import load
from policy import Policy
from tests.test_config import sample


class CounterTests(unittest.TestCase):
    def test_multiboard_counts_and_existing_error(self):
        import sys
        import types
        from pathlib import Path
        from unittest.mock import patch
        from kanban_counter import active_counts
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            boards = root / 'kanban' / 'boards'
            (boards / 'team').mkdir(parents=True)
            def dbpath(board):
                return root / 'kanban.db' if not board or board == 'default' else boards / board / 'kanban.db'
            for board, assignee, status in [('default', 'b', 'blocked'), ('team', 'c', 'triage')]:
                with closing(sqlite3.connect(dbpath(board))) as conn:
                    conn.execute('CREATE TABLE tasks (assignee TEXT, status TEXT)')
                    conn.execute('INSERT INTO tasks VALUES (?, ?)', (assignee, status))
                    conn.commit()
            module = types.ModuleType('hermes_cli.kanban_db')
            module.kanban_db_path = dbpath
            module.boards_root = lambda: boards
            package = types.ModuleType('hermes_cli'); package.__path__ = []
            with patch.dict(sys.modules, {'hermes_cli': package, 'hermes_cli.kanban_db': module}):
                self.assertEqual(active_counts('team'), ({'b': 1, 'c': 1}, 2))
                self.assertEqual(active_counts('new'), ({'b': 1, 'c': 1}, 2))
                self.assertFalse(dbpath('new').exists())
                (boards / 'bad').mkdir()
                dbpath('bad').write_text('invalid')
                with self.assertRaises(sqlite3.DatabaseError):
                    active_counts('team')

    def test_nullable_and_zero(self):
        raw = sample()
        del raw['global_max_active']
        del raw['profiles']['b']['max_active']
        config = load(raw)
        self.assertIsNone(config.global_max_active)
        self.assertIsNone(config.profiles['b']['max_active'])
        self.assertTrue(Policy(config).authorize('a', 'b', {}, 100).allowed)
        raw['global_max_active'] = 0
        self.assertFalse(Policy(load(raw)).authorize('a', 'b', {}, 0).allowed)
        raw['global_max_active'] = None
        raw['profiles']['b']['max_active'] = 0
        self.assertFalse(Policy(load(raw)).authorize('a', 'b', {}, 0).allowed)

    def test_sqlite_counts_and_missing_database(self):
        from kanban_counter import count_path
        with tempfile.TemporaryDirectory() as directory:
            path = os.path.join(directory, 'board.db')
            with closing(sqlite3.connect(path)) as conn:
                conn.execute('CREATE TABLE tasks (id TEXT PRIMARY KEY, title TEXT NOT NULL, assignee TEXT, status TEXT NOT NULL, created_at INTEGER NOT NULL)')
                for i, status in enumerate(['ready', 'running', 'scheduled', 'todo', 'done', 'archived', 'blocked', 'review', 'triage']):
                    conn.execute('INSERT INTO tasks VALUES (?, ?, ?, ?, ?)', (str(i), 'title', 'b', status, 1))
                conn.execute("INSERT INTO tasks VALUES ('x', 'title', NULL, 'ready', 1)")
                conn.commit()
            self.assertEqual(count_path(path), ({'b': 6}, 6))  # unassigned cards occupy no agent's capacity
            self.assertEqual(count_path(os.path.join(directory, 'missing.db')), ({}, 0))
            self.assertFalse(os.path.exists(os.path.join(directory, 'missing.db')))
