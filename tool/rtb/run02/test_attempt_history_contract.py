import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

from attempt_history_contract import recover, write_output


class AttemptHistoryContractTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.directory = Path(self.tmp.name)
        self.time = datetime(2025, 1, 2, 3, 4, 5, 123456, tzinfo=timezone.utc)
        self.a = 'a' * 32
        self.b = 'b' * 32

    def test_same_second_reverse_recovery_and_replay(self):
        next_time = self.time + timedelta(microseconds=1)
        first = write_output(self.directory, self.time, 'first', self.a, attempt_timestamp=self.time)
        second = write_output(self.directory, next_time, 'second', self.b, attempt_timestamp=next_time)
        self.assertNotEqual(first, second)
        self.assertLess(first.name, second.name)
        rows = recover(self.directory, [(self.b, next_time), (self.a, self.time)], lambda _: None)
        self.assertEqual(rows, [(self.b, 'second'), (self.a, 'first')])
        self.assertEqual(write_output(self.directory, self.time, 'first', self.a, attempt_timestamp=self.time), first)
        self.assertEqual(len(list(self.directory.iterdir())), 2)

    def test_later_save_replay_uses_durable_anchor(self):
        first = write_output(self.directory, self.time, 'first', self.a, attempt_timestamp=self.time)
        replay = write_output(self.directory, self.time + timedelta(seconds=10), 'replayed', self.a,
                              attempt_timestamp=self.time.astimezone(timezone(timedelta(hours=2))))
        self.assertEqual(replay, first)
        self.assertEqual(list(self.directory.iterdir()), [first])
        self.assertEqual(first.read_text(encoding='utf-8'), 'replayed')
        self.assertEqual(recover(self.directory, [(self.a, self.time)], lambda _: None), [(self.a, 'replayed')])

    def test_distinct_second_order_and_utc_precision(self):
        next_time = self.time + timedelta(seconds=1)
        first = write_output(self.directory, self.time, 'one', self.b, attempt_timestamp=self.time)
        later = write_output(self.directory, next_time, 'two', self.a, attempt_timestamp=next_time)
        self.assertLess(first.name, later.name)
        self.assertIn('123456', first.name)
        self.assertEqual(recover(self.directory, [(self.a, next_time), (self.b, self.time)], lambda _: None),
                         [(self.a, 'two'), (self.b, 'one')])

    def test_invalid_ids_create_nothing(self):
        for invalid in ('', '../bad', 'A' * 32, 'a' * 31, 'g' * 32):
            with self.subTest(invalid=invalid):
                with self.assertRaises(ValueError):
                    write_output(self.directory, self.time, 'bad', invalid, attempt_timestamp=self.time)
                self.assertEqual(list(self.directory.iterdir()), [])

    def test_missing_or_invalid_anchor_creates_nothing(self):
        with self.assertRaises(ValueError):
            write_output(self.directory, self.time, 'bad', self.a)
        self.assertEqual(list(self.directory.iterdir()), [])
        for invalid in (None, 'invalid', self.time.replace(tzinfo=None)):
            with self.subTest(invalid=invalid):
                with self.assertRaises(ValueError):
                    write_output(self.directory, self.time, 'bad', self.a, attempt_timestamp=invalid)
                self.assertEqual(list(self.directory.iterdir()), [])

    def test_legacy_fallback_unknown_id_and_missing_metadata(self):
        legacy = write_output(self.directory, self.time, 'legacy')
        self.assertEqual(legacy.name, '2025-01-02_03-04-05.md')
        unknown = write_output(self.directory, self.time, 'unknown', 'c' * 32, attempt_timestamp=self.time)
        orphan = write_output(self.directory, self.time, 'wrong anchor', self.b,
                              attempt_timestamp=self.time + timedelta(seconds=1))
        calls = []
        def fallback(attempt):
            calls.append(attempt)
            return legacy.read_text(encoding='utf-8') if attempt == self.a else None
        self.assertEqual(recover(self.directory, [(self.a, self.time), (self.b, self.time)], fallback),
                         [(self.a, 'legacy'), (self.b, None)])
        self.assertEqual(calls, [self.a, self.b])
        self.assertEqual(unknown.read_text(encoding='utf-8'), 'unknown')
        self.assertEqual(orphan.read_text(encoding='utf-8'), 'wrong anchor')


if __name__ == '__main__':
    unittest.main()
