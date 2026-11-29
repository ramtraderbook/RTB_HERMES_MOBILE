#!/usr/bin/env python3
"""Scan this repository's full git history for secret-shaped strings.

Prints only `commit path rule` for each hit — never the matched value — so the
report can be shared. Exit 1 when anything is found, 0 when clean.
Usage: python tool/rtb/secret_scan.py [--allow FILE]
The allow file lists `commit path rule` lines reviewed as false positives.
"""
import argparse
import re
import subprocess
import sys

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


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument('--allow')
    a = ap.parse_args(argv)
    allowed = set()
    if a.allow:
        with open(a.allow, encoding='utf-8') as f:
            allowed = {l.strip() for l in f if l.strip() and not l.startswith('#')}
    proc = subprocess.Popen(['git', 'log', '-p', '--all', '--no-color', '--unified=0'],
                            stdout=subprocess.PIPE, text=True, encoding='utf-8', errors='replace')
    hits = sorted({h for h in scan(proc.stdout) if ' '.join(h) not in allowed})
    if proc.wait() != 0:
        # An incomplete history walk is not a clean scan.
        print('git log failed: scan incomplete', file=sys.stderr)
        return 2
    for h in hits:
        print(' '.join(h))
    print(f'{len(hits)} finding(s)', file=sys.stderr)
    return 1 if hits else 0


if __name__ == '__main__':
    sys.exit(main())
