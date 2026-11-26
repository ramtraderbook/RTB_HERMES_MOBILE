"""Read current-board queued and running cards without modifying Kanban.

Only todo, scheduled, ready and running represent active commitments. Triage,
blocked, review, done and archived are excluded.
"""
import sqlite3
from contextlib import closing
from pathlib import Path


def count_path(path):
    uri = Path(path).resolve().as_uri() + '?mode=ro'
    with closing(sqlite3.connect(uri, uri=True)) as conn:
        rows = conn.execute("SELECT assignee, COUNT(*) FROM tasks WHERE status IN ('ready', 'running', 'scheduled', 'todo') GROUP BY assignee").fetchall()
    return {assignee: count for assignee, count in rows if assignee is not None}, sum(count for _, count in rows)


def task_assignee(task_id, board):
    from hermes_cli.kanban_db import kanban_db_path
    if not isinstance(task_id, str) or not task_id.strip():
        raise ValueError('invalid task id')
    uri = Path(kanban_db_path(board)).resolve().as_uri() + '?mode=ro'
    with closing(sqlite3.connect(uri, uri=True)) as conn:
        row = conn.execute('SELECT assignee FROM tasks WHERE id=?', (task_id,)).fetchone()
    if row is None or not isinstance(row[0], str) or not row[0].strip():
        raise ValueError('task assignee unavailable')
    return row[0]


def active_counts():
    from hermes_cli.kanban_db import kanban_db_path
    return count_path(kanban_db_path())
