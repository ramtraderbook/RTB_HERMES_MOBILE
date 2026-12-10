#!/usr/bin/env python3
"""Scan this repository's full git history for secret-shaped strings.

Prints only `commit path rule` for each hit — never the matched value — so the
report can be shared. Exit 1 when anything is found, 0 when clean.
Usage: python tool/rtb/secret_scan.py [--allow FILE] [--evidence DIR | --apk FILE]
The allow file lists `commit path rule` lines reviewed as false positives.
"""
import argparse
import os
from pathlib import Path
import re
import subprocess
import sys
import zipfile

MAX_ENTRY = 128 * 1024 * 1024
TEXT_SUFFIXES = {'.txt', '.log', '.json', '.jsonl', '.xml', '.html', '.htm',
                 '.properties', '.yaml', '.yml', '.csv', '.js', '.dart', '.md'}

RULES = {
    'private-key': re.compile(r'-----BEGIN [A-Z ]*PRIVATE KEY-----'),
    'aws-access-key': re.compile(r'\bAKIA[0-9A-Z]{16}\b'),
    'github-token': re.compile(r'\bgh[pousr]_[A-Za-z0-9]{30,}\b'),
    'slack-token': re.compile(r'\bxox[baprs]-[A-Za-z0-9-]{10,}'),
    'telegram-bot-token': re.compile(r'\b[0-9]{8,10}:AA[A-Za-z0-9_-]{30,}\b'),
    'google-api-key': re.compile(r'\bAIza[0-9A-Za-z_-]{35}\b'),
    'openai-key': re.compile(r'\bsk-(?:proj-)?[A-Za-z0-9_-]{32,}\b'),
    'assigned-secret': re.compile(
        r'''(?i)\b(api[_-]?key|secret|token|passw(or)?d)\b\s*[:=]\s*['"][A-Za-z0-9+/_\-]{20,}['"]'''),
}


# Artifact strings can contain a header as UI text; require key-shaped content.
ARTIFACT_PRIVATE_KEY = re.compile(
    r'-----BEGIN ([A-Z ]*PRIVATE KEY)-----[ \t\r\n]*'
    r'(?:(?:[A-Za-z0-9+/][ \t\r\n]*){64}|'
    r'(?:[A-Za-z0-9+/=][ \t\r\n]*)*-----END \1-----)')


def scan(lines):
    commit = path = None
    for raw in lines:
        line = raw.rstrip('\n')
        if line.startswith('commit '):
            commit = line.split()[1][:12]
        elif line.startswith('+++ b/'):
            path = line[6:]
        elif line.startswith('+') and not line.startswith('+++') and commit and path:
            for name, rx in RULES.items():
                if rx.search(line):
                    yield commit, path, name


def artifact_hits(label, path, data):
    # ASCII strings cover dex/native binaries and binary Android resource tables;
    # UTF-16LE covers strings encoded by Android's binary XML/resources.
    texts = (data.decode('utf-8', errors='replace'),
             data.decode('utf-16le', errors='replace'))
    for name, rx in RULES.items():
        if name == 'private-key':
            rx = ARTIFACT_PRIVATE_KEY
        if any(rx.search(text) for text in texts):
            yield label, path, name


def scan_evidence(directory):
    root = Path(directory)
    if not root.is_dir() or root.is_symlink():
        raise ValueError('evidence directory unavailable')
    for current, dirs, files in os.walk(root, followlinks=False, onerror=lambda e: (_ for _ in ()).throw(e)):
        for name in dirs + files:
            if (Path(current) / name).is_symlink():
                raise ValueError('symlink in evidence directory')
        for name in files:
            path = Path(current) / name
            if path.suffix.lower() not in TEXT_SUFFIXES:
                continue
            with path.open('rb') as f:
                data = f.read(MAX_ENTRY + 1)
            if len(data) > MAX_ENTRY:
                raise ValueError('evidence file exceeds size limit')
            yield from artifact_hits('evidence', path.relative_to(root).as_posix(), data)


def scan_apk(filename):
    with zipfile.ZipFile(filename) as archive:
        for entry in archive.infolist():
            name = entry.filename
            if entry.is_dir():
                continue
            if not (Path(name).suffix.lower() in TEXT_SUFFIXES or
                    name == 'resources.arsc' or
                    re.fullmatch(r'classes\d*\.dex', name) or
                    (name.startswith('lib/') and name.endswith('.so'))):
                continue
            if entry.file_size > MAX_ENTRY:
                raise ValueError('APK entry exceeds size limit')
            with archive.open(entry) as f:
                data = f.read(MAX_ENTRY + 1)
            if len(data) > MAX_ENTRY:
                raise ValueError('APK entry exceeds size limit')
            yield from artifact_hits('apk', name, data)


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument('--allow', help='file of exact scope path rule exceptions')
    modes = ap.add_mutually_exclusive_group()
    modes.add_argument('--evidence', metavar='DIR', help='scan evidence text files recursively')
    modes.add_argument('--apk', metavar='FILE', help='scan text and printable binary strings in an APK')
    a = ap.parse_args(argv)
    allowed = set()
    if a.allow:
        with open(a.allow, encoding='utf-8') as f:
            allowed = {l.strip() for l in f if l.strip() and not l.startswith('#')}
    if a.evidence or a.apk:
        try:
            source = scan_evidence(a.evidence) if a.evidence else scan_apk(a.apk)
            hits = sorted({h for h in source if ' '.join(h) not in allowed})
        except (OSError, ValueError, zipfile.BadZipFile, RuntimeError, EOFError):
            print('artifact scan failed: scan incomplete', file=sys.stderr)
            return 2
    else:
        proc = subprocess.Popen(['git', 'log', '-p', '--all', '--no-color', '--unified=0'],
                                stdout=subprocess.PIPE, text=True, encoding='utf-8', errors='replace')
        hits = sorted({h for h in scan(proc.stdout) if ' '.join(h) not in allowed})
        if proc.wait() != 0:
            print('git log failed: scan incomplete', file=sys.stderr)
            return 2
    for h in hits:
        print(' '.join(h))
    print(f'{len(hits)} finding(s)', file=sys.stderr)
    return 1 if hits else 0


if __name__ == '__main__':
    sys.exit(main())
