"""Disposable model of attempt-addressed output, not a Hermes implementation."""
import re
from datetime import datetime, timezone


_ID = re.compile(r'[0-9a-f]{32}\Z')


def _utc(timestamp):
    if not isinstance(timestamp, datetime) or timestamp.utcoffset() is None:
        raise ValueError('timestamp must be timezone-aware')
    return timestamp.astimezone(timezone.utc)


def _identified_path(directory, attempt_id, attempt_timestamp):
    if not isinstance(attempt_id, str) or not _ID.fullmatch(attempt_id):
        raise ValueError('invalid attempt ID')
    utc = _utc(attempt_timestamp)
    return directory / (utc.strftime('%Y-%m-%d_%H-%M-%S.%fZ_') + attempt_id + '.md')


def write_output(directory, timestamp, body, attempt_id=None, *, attempt_timestamp=None):
    if attempt_id is None:
        path = directory / (_utc(timestamp).strftime('%Y-%m-%d_%H-%M-%S') + '.md')
    else:
        path = _identified_path(directory, attempt_id, attempt_timestamp)
    path.write_text(body, encoding='utf-8')
    return path


def recover(directory, attempts, legacy_fallback):
    rows = []
    for attempt_id, timestamp in attempts:
        path = _identified_path(directory, attempt_id, timestamp)
        body = path.read_text(encoding='utf-8') if path.is_file() else legacy_fallback(attempt_id)
        rows.append((attempt_id, body))
    return rows
