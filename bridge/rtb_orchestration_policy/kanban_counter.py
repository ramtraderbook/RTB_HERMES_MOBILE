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


def active_counts():
    from hermes_cli.kanban_db import kanban_db_path
    return count_path(kanban_db_path())
