import os
import sqlite3
import unittest
from unittest.mock import patch

from tests.test_register import RegisterTests as _Base


class FaultTests(_Base):
    # Reuse the base fixtures without re-running its tests here.
    _base_tests = [n for n in dir(_Base) if n.startswith('test_')]

    def setUp(self):
        super().setUp()
        env = patch.dict(os.environ, {'LOCALAPPDATA': self.temp.name})
        env.start()
        self.addCleanup(env.stop)

    def test_locked_counter_blocks_only_delegation(self):
        def locked(board=None):
            raise sqlite3.OperationalError('database is locked')
        hook = self.hook(counter=locked)
        self.assertEqual(hook('message_agent', {'target': 'b'}),
                         {'action': 'block', 'message': 'Delegation refused: quota unavailable'})
        self.assertIsNone(hook('read_file', {}))

    def test_unreadable_reload_recovers(self):
        hook = self.hook()
        self.assertIsNone(hook('message_agent', {'target': 'b'}))
        path = self.env['RTB_ORCH_POLICY_CONFIG']
        stat = os.stat(path)
        os.utime(path, ns=(stat.st_atime_ns, stat.st_mtime_ns + 1000000000))
        with patch('pathlib.Path.open', side_effect=PermissionError('denied')):
            self.assertEqual(hook('message_agent', {'target': 'b'})['action'], 'block')
            self.assertIsNone(hook('read_file', {}))
        self.assertIsNone(hook('message_agent', {'target': 'b'}))


for _name in FaultTests._base_tests:
    if _name not in FaultTests.__dict__:
        setattr(FaultTests, _name, None)
