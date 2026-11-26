from contextlib import closing
import os
import sqlite3
import tempfile
import unittest

from config import load
from policy import Policy
from tests.test_config import sample


class CounterTests(unittest.TestCase):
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
            self.assertEqual(count_path(path), ({'b': 4}, 5))
            with self.assertRaises(sqlite3.OperationalError):
                count_path(os.path.join(directory, 'missing.db'))
            self.assertFalse(os.path.exists(os.path.join(directory, 'missing.db')))
