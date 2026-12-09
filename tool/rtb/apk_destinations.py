#!/usr/bin/env python3
"""Inventory APK literals or check a host-only capture against the documented policy."""
import argparse
import csv
import json
import re
import sys
import zipfile
from pathlib import Path
from urllib.parse import urlsplit

POLICY = Path(__file__).resolve().parents[2] / 'docs' / 'network-destinations.md'
MAX_ENTRY = 128 * 1024 * 1024
MAX_TOTAL = 512 * 1024 * 1024
HOST = re.compile(r'(?<![A-Za-z0-9_-])(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}(?![A-Za-z0-9_-])')


def normalize(value):
    value = value.strip()
    if '://' in value:
        parsed = urlsplit(value)
        if parsed.scheme not in ('http', 'https') or not parsed.hostname or parsed.username:
            raise ValueError('invalid host or URL')
        value = parsed.hostname
    value = value.lower().rstrip('.')
    if not HOST.fullmatch(value):
        raise ValueError('invalid host: ' + value)
    return value


def policy_hosts():
    text = POLICY.read_text(encoding='utf-8')
    block = text.split('<!-- allowlist:start -->', 1)[1].split('<!-- allowlist:end -->', 1)[0]
    return {normalize(line.strip()[2:].split(' | ', 1)[0]) for line in block.splitlines() if line.startswith('- ')}


def static_hosts(path):
    found = set()
    total = 0
    with zipfile.ZipFile(path) as apk:
        for entry in apk.infolist():
            name = entry.filename
            if not (re.fullmatch(r'classes\d*\.dex', name) or name == 'resources.arsc'
                    or name.startswith(('res/', 'assets/', 'lib/'))):
                continue
            total += entry.file_size
            if entry.file_size > MAX_ENTRY or total > MAX_TOTAL:
                raise ValueError('APK scan size limit exceeded')
            data = apk.read(entry)
            # Search ASCII-compatible bytes and UTF-16LE resource strings.
            for text in (data.decode('latin1'), data.decode('utf-16le', errors='ignore')):
                found.update(match.group().lower() for match in HOST.finditer(text))
    if not found:
        raise ValueError('no host literals found; scan cannot establish coverage')
    return found


def captured_hosts(path):
    with path.open(encoding='utf-8-sig', newline='') as stream:
        if path.suffix.lower() == '.json':
            rows = json.load(stream)
            if not isinstance(rows, list) or not all(isinstance(row, str) for row in rows):
                raise ValueError('JSON must be an array of host strings')
        elif path.suffix.lower() == '.csv':
            reader = csv.DictReader(stream)
            if reader.fieldnames != ['host']:
                raise ValueError('CSV must have exactly one host column')
            records = list(reader)
            if any(row['host'] is None or len(row) != 1 for row in records):
                raise ValueError('invalid CSV row')
            rows = [row['host'] for row in records]
        else:
            raise ValueError('capture must be CSV or JSON')
    if not rows:
        raise ValueError('empty capture')
    return {normalize(row) for row in rows}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode', choices=['static', 'dynamic'])
    parser.add_argument('input', type=Path, help='APK or host-only CSV/JSON')
    parser.add_argument('--dashboard', help='exact runtime Dashboard hostname')
    args = parser.parse_args()
    try:
        allowed = policy_hosts()
        if args.dashboard:
            allowed.add(normalize(args.dashboard))
        hosts = static_hosts(args.input) if args.mode == 'static' else captured_hosts(args.input)
        unexpected = hosts - allowed
        for host in sorted(hosts):
            print(('UNEXPECTED ' if host in unexpected else 'allowed ') + host)
        return 1 if unexpected else 0
    except (OSError, ValueError, IndexError, KeyError, zipfile.BadZipFile) as error:
        print('error: ' + str(error), file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())
