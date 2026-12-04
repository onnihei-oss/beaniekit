#!/usr/bin/env python3
"""Rewrite PACKAGE_MANIFEST.json from the files Git tracks.

The native UI fixtures copy exactly these paths into a disposable workspace
(tests/NativeUI/make_project.py), so the list must match the checkout.
Only tracked files are listed: ignored local data, settings and build output
never enter a fixture. Run it after adding, removing or renaming a tracked file;
tests/test_package_manifest.py fails until you do.

Usage: python3 -B scripts/update_package_manifest.py [--check]
"""
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MANIFEST = ROOT / 'PACKAGE_MANIFEST.json'


def tracked_paths():
    out = subprocess.run(['git', '-C', str(ROOT), 'ls-files', '-z'], check=True, capture_output=True).stdout
    paths = sorted({p for p in out.decode('utf-8').split('\0') if p and p != MANIFEST.name})
    # A tracked path deleted in the working tree cannot be copied into a fixture.
    return [p for p in paths if (ROOT / p).is_file()]


def build():
    return {
        'package': 'BeanieKit source tree',
        'purpose': 'Paths copied into disposable native UI fixture workspaces. Tracked files only; '
                   'no local-data, local-config, build output or personal state.',
        'generator': 'scripts/update_package_manifest.py',
        'entries': [{'path': p} for p in tracked_paths()],
    }


def main(argv):
    manifest = build()
    text = json.dumps(manifest, indent=1, ensure_ascii=False) + '\n'
    if '--check' in argv:
        current = MANIFEST.read_text(encoding='utf-8') if MANIFEST.exists() else ''
        if current != text:
            print('PACKAGE_MANIFEST.json is out of date: run python3 -B scripts/update_package_manifest.py', file=sys.stderr)
            return 1
        return 0
    MANIFEST.write_text(text, encoding='utf-8')
    print(f'PACKAGE_MANIFEST.json: {len(manifest["entries"])} tracked paths')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
