#!/usr/bin/env python3
"""Inventory APK literals or check a host-only capture against the documented policy."""
import argparse
import csv
import json
import re
import sys
import time
import zipfile
from pathlib import Path
from urllib.parse import urlsplit

POLICY = Path(__file__).with_name('apk-destinations-policy.json')
MAX_ENTRY = 128 * 1024 * 1024
CHUNK_SIZE = 1024 * 1024
OVERLAP = 512
MAX_SECONDS = 120
HOST = re.compile(r'(?<![A-Za-z0-9_-])(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}(?![A-Za-z0-9_-])')
URL_HOST = re.compile(r'(?<![A-Za-z0-9+.-])(?:https?|wss?)://((?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63})(?![A-Za-z0-9_.@-])', re.I)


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
    entries = json.loads(POLICY.read_text(encoding='utf-8'))
    if not isinstance(entries, list) or not entries:
        raise ValueError('invalid destination policy')
    categories = {name: set() for name in ('automatic', 'user-initiated', 'inert')}
    seen = set()
    for entry in entries:
        if not isinstance(entry, dict) or set(entry) != {'host', 'category', 'justification', 'source path'}:
            raise ValueError('invalid destination policy entry')
        if not all(isinstance(value, str) and value.strip() for value in entry.values()):
            raise ValueError('missing destination policy evidence')
        host = normalize(entry['host'])
        category = entry['category']
        if category not in categories or host in seen:
            raise ValueError('invalid or duplicate destination category')
        seen.add(host)
        categories[category].add(host)
    return categories


def static_hosts(path):
    found = set()
    deadline = time.monotonic() + MAX_SECONDS
    with zipfile.ZipFile(path) as apk:
        debug = 'assets/flutter_assets/kernel_blob.bin' in apk.namelist()
        for entry in apk.infolist():
            name = entry.filename
            if debug and name in {'assets/flutter_assets/kernel_blob.bin', 'assets/flutter_assets/isolate_snapshot_data', 'assets/flutter_assets/vm_snapshot_data'}:
                print('skipped: debug-only ' + name, file=sys.stderr)
                continue
            if not (re.fullmatch(r'classes\d*\.dex', name) or name == 'resources.arsc'
                    or name.startswith(('res/', 'assets/', 'lib/'))):
                continue
            if time.monotonic() >= deadline:
                raise ValueError('incomplete scan: time limit at ' + name)
            read = 0
            tail = b''
            with apk.open(entry) as stream:
                while read < min(entry.file_size, MAX_ENTRY):
                    if time.monotonic() >= deadline:
                        break
                    chunk = stream.read(min(CHUNK_SIZE, MAX_ENTRY - read, entry.file_size - read))
                    if not chunk:
                        raise ValueError('incomplete APK entry')
                    read += len(chunk)
                    data = tail + chunk
                    # Preserve overlap for hostnames spanning reads and UTF-16 alignment.
                    for text in (data.decode('latin1'), data.decode('utf-16le', errors='ignore')):
                        found.update(match.group(1).lower() for match in URL_HOST.finditer(text))
                    tail = data[-OVERLAP:]
            if read < entry.file_size:
                reason = 'time limit' if time.monotonic() >= deadline else 'entry limit'
                raise ValueError('incomplete scan: ' + name + ' (' + reason + ')')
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
        categories = policy_hosts()
        automatic = categories['automatic']
        user_initiated = categories['user-initiated']
        inert = categories['inert']
        if args.dashboard:
            automatic.add(normalize(args.dashboard))
        hosts = static_hosts(args.input) if args.mode == 'static' else captured_hosts(args.input)
        unclassified = hosts - automatic - (user_initiated | inert if args.mode == 'static' else set())
        for host in sorted(hosts):
            if args.mode == 'dynamic':
                category = 'UNEXPECTED' if host in unclassified else 'allowed'
            else:
                category = 'automatic' if host in automatic else 'user-initiated' if host in user_initiated else 'inert' if host in inert else 'unclassified'
            print(category + ' ' + host)
        return 1 if unclassified else 0
    except (OSError, ValueError, IndexError, KeyError, zipfile.BadZipFile) as error:
        print('error: ' + str(error), file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())
