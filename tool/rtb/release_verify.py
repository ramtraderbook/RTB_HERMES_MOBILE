#!/usr/bin/env python3
"""Build and verify a private RTB release APK, without publishing it."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
PACKAGE = 'com.rtb.hermes.mobile'


def signing_configured():
    value = os.environ.get('RTB_KEY_PROPERTIES', '').strip()
    path = Path(value)
    return bool(value and path.is_absolute() and path.is_file() and not path.resolve().is_relative_to(ROOT.resolve()))


def sdk_tool(name):
    sdk = Path(os.environ.get('ANDROID_SDK_ROOT') or os.environ.get('ANDROID_HOME') or '')
    suffix = '.bat' if os.name == 'nt' else ''
    if name == 'apksigner':
        matches = sorted((sdk / 'build-tools').glob('*/' + name + suffix), reverse=True)
        return str(matches[0]) if matches else name
    candidate = sdk / 'cmdline-tools/latest/bin' / (name + suffix)
    return str(candidate) if candidate.is_file() else name


def flutter_launcher():
    if os.name == 'nt':
        return shutil.which('flutter.bat') or shutil.which('flutter') or 'flutter.bat'
    return shutil.which('flutter') or 'flutter'


class DestinationOutput(str):
    def __new__(cls, output, warnings):
        instance = super().__new__(cls, output)
        instance.incomplete_entries = sum(line.startswith(('TRUNCATED ', 'SKIPPED ')) for line in warnings.splitlines())
        prefix = 'skipped: debug-only '
        allowed = {'assets/flutter_assets/kernel_blob.bin', 'assets/flutter_assets/isolate_snapshot_data', 'assets/flutter_assets/vm_snapshot_data'}
        instance.debug_skipped_entries = [line[len(prefix):] for line in warnings.splitlines()
                                          if line.startswith(prefix) and line[len(prefix):] in allowed]
        return instance


class DestinationFailure(RuntimeError):
    def __init__(self, output):
        super().__init__('destination check failed')
        self.output = output


def destination_hosts(output):
    result = {'automatic': [], 'user-initiated': [], 'inert': [], 'unclassified': [], 'unexpected-automatic': []}
    for line in output.splitlines():
        match = re.fullmatch(r'(automatic|user-initiated|inert|unclassified|unexpected-automatic) ((?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63})', line)
        if match:
            result[match.group(1)].append(match.group(2).lower())
    return result


def run_step(step, args):
    result = subprocess.run(args, cwd=ROOT, capture_output=True, text=True, errors='replace')
    output = DestinationOutput(result.stdout, result.stderr) if step == 'destinations' else result.stdout
    if result.returncode:
        if step == 'destinations':
            raise DestinationFailure(output)
        raise RuntimeError('step failed')
    return output


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('label', help='report label (letters, digits, underscore or hyphen)')
    parser.add_argument('--apk', type=Path, help='verify an existing signed APK instead of building')
    parser.add_argument('--accept-incomplete', action='store_true', help='accept an incomplete destination scan (recorded in report)')
    args = parser.parse_args(argv)
    if not re.fullmatch(r'[A-Za-z0-9_-]+', args.label):
        parser.error('invalid label')
    out = ROOT / '.toolchain/evidence' / ('release-' + args.label)
    report = {'status': 'fail', 'steps': [], 'sha256': None, 'signer_sha256': None,
              'accept_incomplete': args.accept_incomplete}
    apk = args.apk.resolve() if args.apk else ROOT / 'build/app/outputs/flutter-apk/app-full-release.apk'
    step = 'sign-preflight'
    try:
        if not args.apk:
            if not signing_configured():
                raise ValueError('Release signing is not configured; set RTB_KEY_PROPERTIES to an external properties file.')
            step = 'build'
            run_step('build', [flutter_launcher(), 'build', 'apk', '--release', '--flavor', 'full'])
            report['steps'].append('build')
        step = 'package'
        package = run_step('package', [sdk_tool('apkanalyzer'), 'manifest', 'application-id', str(apk)]).strip()
        if package != PACKAGE:
            raise ValueError('APK package ID does not match com.rtb.hermes.mobile.')
        report['steps'].append('package')
        if args.apk:
            step = 'version'
            pubspec = (ROOT / 'pubspec.yaml').read_text(encoding='utf-8')
            versions = re.findall(r'^version:\s*([^\s+#]+)\+(\d+)\s*(?:#.*)?$', pubspec, re.M)
            if len(versions) != 1:
                raise ValueError('Pubspec must contain exactly one version name and build number.')
            name = run_step('version-name', [sdk_tool('apkanalyzer'), 'manifest', 'version-name', str(apk)]).strip()
            code = run_step('version-code', [sdk_tool('apkanalyzer'), 'manifest', 'version-code', str(apk)]).strip()
            if (name, code) != versions[0]:
                raise ValueError('APK version does not match pubspec version.')
            report['steps'].append('version')
        step = 'signature'
        signature = run_step('signature', [sdk_tool('apksigner'), 'verify', '--verbose', '--print-certs', str(apk)])
        if not re.search(r'Verified using v[2-9] scheme .*: true', signature, re.I):
            raise ValueError('APK lacks a verified v2 or newer signature.')
        counts = re.findall(r'^Number of signers: (\d+)\s*$', signature, re.I | re.M)
        digests = re.findall(r'^(?:Signer #\d+|V[2-9](?:\.\d+)? Signer): certificate SHA-256 digest: ([0-9a-f]{64})\s*$', signature, re.I | re.M)
        # Older apksigner prints "Signer #1 certificate" without a colon.
        digests += re.findall(r'^Signer #\d+ certificate SHA-256 digest: ([0-9a-f]{64})\s*$', signature, re.I | re.M)
        unique = {digest.lower() for digest in digests}
        if len(unique) != 1 or (counts and counts != ['1']):
            raise ValueError('Expected exactly one signer SHA-256 digest.')
        report['signer_sha256'] = unique.pop()
        report['steps'].append('signature')
        step = 'sha256'
        with apk.open('rb') as stream:
            digest = hashlib.sha256()
            for block in iter(lambda: stream.read(1024 * 1024), b''):
                digest.update(block)
        report['sha256'] = digest.hexdigest()
        report['steps'].append('sha256')
        step = 'secrets'
        run_step('secrets', [sys.executable, str(ROOT / 'tool/rtb/secret_scan.py'), '--apk', str(apk)])
        report['steps'].append('secrets')
        step = 'destinations'
        try:
            output = run_step('destinations', [sys.executable, str(ROOT / 'tool/rtb/apk_destinations.py'), 'static', str(apk)])
        except DestinationFailure as failure:
            report['destinations'] = destination_hosts(failure.output)
            report['destination_incomplete_entries'] = failure.output.incomplete_entries
            report['destination_debug_skipped_entries'] = failure.output.debug_skipped_entries
            raise
        report['destinations'] = destination_hosts(output)
        report['destination_incomplete_entries'] = getattr(output, 'incomplete_entries', 0)
        report['destination_debug_skipped_entries'] = getattr(output, 'debug_skipped_entries', [])
        if report['destination_incomplete_entries'] and not args.accept_incomplete:
            raise ValueError('Destination scan incomplete; review and explicitly accept incomplete coverage if appropriate.')
        report['steps'].append('destinations')
        report['status'] = 'pass'
    except (OSError, RuntimeError, ValueError) as error:
        # Never record subprocess output or exception text from external tools.
        report['failed_step'] = step
        report['error'] = str(error) if isinstance(error, ValueError) else 'Verification step failed; no external output retained.'
    try:
        out.mkdir(parents=True, exist_ok=True)
        (out / 'report.json').write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8')
        lines = ['# Release verification', '', 'Status: ' + report['status'], '',
                 'Completed steps: ' + ', '.join(report['steps']),
                 'APK SHA-256: ' + str(report['sha256']),
                 'Signer SHA-256: ' + str(report['signer_sha256'])]
        if 'destinations' in report:
            lines.append('Destination incomplete entries: ' + str(report['destination_incomplete_entries']))
            lines.append('Debug-only skipped entries: ' + (', '.join(report['destination_debug_skipped_entries']) or 'none'))
            lines.append('Accept incomplete: ' + str(report['accept_incomplete']).lower())
            for category, hosts in report['destinations'].items():
                lines.append(category.capitalize() + ' hosts: ' + (', '.join(hosts) or 'none'))
        if 'error' in report:
            lines.append('Failed step: ' + report['failed_step'])
            lines.append('Error: ' + report['error'])
        (out / 'report.md').write_text('\n'.join(lines) + '\n', encoding='utf-8')
    except OSError:
        print('Could not write release report.', file=sys.stderr)
        return 1
    print('Release verification: ' + report['status'])
    if 'error' in report:
        print(report['error'], file=sys.stderr)
    if report['signer_sha256']:
        print('Signer SHA-256: ' + report['signer_sha256'])
    return 0 if report['status'] == 'pass' else 1


if __name__ == '__main__':
    sys.exit(main())
