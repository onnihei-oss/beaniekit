#!/usr/bin/env python3
"""Does this Claude CLI hold a first-party subscription sign-in? Runs only `auth status --json`.

Prints one JSON line: {"ok": true, "plan": "<subscriptionType>", "version": "<x.y.z or null>"} or {"ok": false, "reason": "<short reason>"}.
Nothing from the CLI's own output is ever printed; reasons are fixed phrases. No model call, no API fallback."""
import argparse
import json
import re
import os
from pathlib import Path
import sys
import tempfile
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))  # needed under python -I (app launches it isolated)
import live_service as live

TIMEOUT=20

def probe(binary, runner=None):
    runner=runner or live.bounded_process
    try:
        with tempfile.TemporaryDirectory(prefix='claude-probe-') as folder:
            home=Path(os.path.expanduser('~'))
            auth,_=live.commands('claude',binary,Path(folder),live.sandbox_profile(home))
            raw=runner(auth,'',folder,live.clean_environment(),TIMEOUT)
            # Same sandbox prefix, `--version` only: the app compares it with the tested version (M8).
            version_raw=runner(auth[:4]+['--version'],'',folder,live.clean_environment(),10)
    except (OSError,live.LiveError,ValueError):
        return dict(ok=False,reason='could not be started')
    state=raw.get('state') if isinstance(raw,dict) else None
    if state=='timedOut' or (isinstance(raw,dict) and raw.get('deadlineExceeded')): return dict(ok=False,reason='did not answer in %d seconds'%TIMEOUT)
    if state!='succeeded': return dict(ok=False,reason='not signed in')
    try: live.check_auth('claude',raw)
    except (live.LiveError,ValueError,KeyError,TypeError,AttributeError) as error:
        if 'unreadable' in str(error): return dict(ok=False,reason='status was unreadable')
        return dict(ok=False,reason='not a Claude subscription sign-in')
    return dict(ok=True,plan=json.loads(raw['stdout']).get('subscriptionType'),version=version_of(version_raw))

def version_of(raw):
    """Only a dotted version number from `--version`, never other CLI text."""
    if not isinstance(raw,dict) or raw.get('state')!='succeeded': return None
    found=re.search(r'\d+(?:\.\d+){1,3}',raw.get('stdout') or '')
    return found.group(0) if found else None

def main(argv=None):
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--binary',required=True)
    args=parser.parse_args(argv)
    print(json.dumps(probe(args.binary),separators=(',',':')))
    return 0

if __name__=='__main__':raise SystemExit(main())
