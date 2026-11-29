"""Count active Kanban cards read-only across every existing board.

todo, scheduled, ready, running, blocked and triage occupy a profile's quota
(blocked/triage cards can be unblocked later without a new create). review,
done and archived do not. A board whose database does not exist yet counts as
zero and is never created; an error on an existing database propagates so the
hook denies with "quota unavailable".
"""
import os
import sqlite3
from contextlib import closing
from pathlib import Path

ACTIVE_STATUSES = ('ready', 'running', 'scheduled', 'todo', 'blocked', 'triage')
_ACTIVE_SQL = ', '.join("'%s'" % s for s in ACTIVE_STATUSES)


def count_path(path):
    path = Path(path)
    if not path.exists():
        return {}, 0
    uri = path.resolve().as_uri() + '?mode=ro'
    with closing(sqlite3.connect(uri, uri=True)) as conn:
        rows = conn.execute('SELECT assignee, COUNT(*) FROM tasks WHERE assignee IS NOT NULL AND status IN (%s) GROUP BY assignee' % _ACTIVE_SQL).fetchall()
    return {assignee: count for assignee, count in rows if assignee is not None}, sum(count for _, count in rows)


def task_assignee(task_id, board):
    from hermes_cli.kanban_db import kanban_db_path
    if not isinstance(task_id, str) or not task_id.strip():
        raise ValueError('invalid task id')
    uri = Path(kanban_db_path(board)).resolve().as_uri() + '?mode=ro'
    with closing(sqlite3.connect(uri, uri=True)) as conn:
        row = conn.execute('SELECT assignee, status FROM tasks WHERE id=?', (task_id,)).fetchone()
    if row is None or not isinstance(row[0], str) or not row[0].strip():
        raise ValueError('task assignee unavailable')
    return row[0], row[1]


def active_counts(board=None):
    """Per-profile and global counts summed over all boards (board is the write target)."""
    from hermes_cli.kanban_db import boards_root, kanban_db_path
    paths = {Path(kanban_db_path('default')), Path(kanban_db_path(board or 'default'))}
    root = Path(boards_root())
    if root.exists():
        paths.update(child / 'kanban.db' for child in root.iterdir() if child.is_dir())
    per_profile, total = {}, 0
    unique_paths = {os.path.normcase(str(path.resolve())): path.resolve() for path in paths}
    for path in unique_paths.values():
        counts, subtotal = count_path(path)
        total += subtotal
        for name, n in counts.items():
            per_profile[name] = per_profile.get(name, 0) + n
    return per_profile, total
