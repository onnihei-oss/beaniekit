#!/usr/bin/env python3
"""Manual, workspace-local Ollama server. Never installs, downloads or generates."""
import json
import os
from pathlib import Path
import socket
import sys


def isolation_profile(root, home):
    quote = lambda p: json.dumps(str(p))
    protected = [home / '.codex', home / '.claude']
    return '\n'.join([
        '(version 1)', '(allow default)',
        '(deny file-write* (require-all '
        f'(require-not (subpath {quote(root)})) '
        '(require-not (literal "/dev/null")) '
        '(require-not (literal "/dev/tty"))))',
        '(deny file-read* ' + ' '.join(f'(subpath {quote(p)})' for p in protected)
        + f' (literal {quote(home / ".claude.json")}))',
        # Metadata permits the official CLI's existing-key check. Key/config
        # contents and all global writes remain inaccessible to the server.
        f'(deny file-read-data (subpath {quote(home / ".ollama")}))',
        '(deny network*)',
        '(allow network-inbound (local ip "localhost:*"))',
        '(allow network-outbound (remote ip "localhost:*"))', ''
    ])


def server_environment(root, source):
    # Preserve HOME exactly; never move the user's home or inherit provider keys,
    # proxy settings, dynamic library overrides or unrelated Ollama options.
    env = {k: source[k] for k in ('HOME', 'USER', 'LOGNAME', 'LANG') if k in source}
    env.update(PATH='/usr/bin:/bin', TMPDIR=str(root / 'tmp') + '/',
               OLLAMA_HOST='127.0.0.1:11434', OLLAMA_MODELS=str(root / 'models'),
               OLLAMA_NO_CLOUD='1', OLLAMA_NUM_PARALLEL='1',
               OLLAMA_MAX_LOADED_MODELS='1', OLLAMA_MAX_QUEUE='1',
               OLLAMA_CONTEXT_LENGTH='2048', OLLAMA_KEEP_ALIVE='30s',
               OLLAMA_NOPRUNE='1', OLLAMA_NOHISTORY='1', OLLAMA_LOAD_TIMEOUT='60s')
    return env


def main():
    if sys.argv[1:] != ['serve']:
        raise SystemExit('Usage: python3 scripts/local_ollama.py serve\n'
                         'Manual server only. Use native Roundtable approval for each trial.')
    root = Path(__file__).resolve().parents[1] / 'local-data' / 'ollama'
    home = Path.home()
    executable = root / 'runtime' / 'ollama'
    if root.resolve() != root or (root / 'runtime').is_symlink() or executable.is_symlink() or not executable.is_file():
        raise SystemExit('Workspace Ollama is not installed. This helper never installs it.')
    if not (home / '.ollama' / 'id_ed25519').is_file():
        raise SystemExit('Ollama first-start identity is missing. No global files were created.')
    with socket.socket() as probe:
        probe.settimeout(1)
        if probe.connect_ex(('127.0.0.1', 11434)) == 0:
            raise SystemExit('Port 11434 is already in use. Existing service left untouched.')
    for name in ('tmp', 'logs'):
        if (root / name).is_symlink():
            raise SystemExit('Runtime directories must not be redirected by symlinks.')
        (root / name).mkdir(exist_ok=True)
    profile = isolation_profile(root, home)
    print('Ollama: manual loopback-only server; cloud disabled; global files read-only.\n'
          'Keep this Terminal open. Control-C stops the server.\n'
          'Every native planning trial still needs fresh approval.', flush=True)
    os.execve('/usr/bin/sandbox-exec',
              ['sandbox-exec', '-p', profile, str(executable), 'serve'],
              server_environment(root.resolve(), os.environ))


if __name__ == '__main__':
    main()
