#!/usr/bin/env python3
"""Start a repo CLI in its own process group for native cancellation.

No shell or provider invocation. The native bridge validates its fixed commands
and execution approvals before calling this helper. This helper is not a security sandbox.
"""
import os
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
ALLOWED = {"roundtable/team_runner.py", "guardian/beaniekit_guardian.py", "guardian/storage_review.py", "guardian/storage_batch_cli.py", "guardian/storage_folders.py", "guardian/fixture_archive.py", "guardian/copy_plan.py", "guardian/restore_plan.py",
           "toolbox/audit.py", "scripts/link_shared_skills.py", "webstudio/site_audit.py"}


def main():
    if len(sys.argv) < 2 or sys.argv[1] not in ALLOWED:
        raise SystemExit("Unknown BeanieKit script")
    script = ROOT / sys.argv[1]
    if script.is_symlink() or script.resolve().parent != script.parent.resolve():
        raise SystemExit("Redirected script is not allowed")
    # Foundation Process already creates a child process group on macOS.
    # In a normal terminal launch, create a session/group here instead.
    if os.getpgrp() != os.getpid():
        os.setsid()
    # -E -s: ignore PYTHON* variables and the user's site-packages, but keep the script's folder on
    # sys.path, because engines import their sibling modules.
    os.execv(sys.executable, [sys.executable, "-E", "-s", "-B", str(script), *sys.argv[2:]])


if __name__ == "__main__":
    main()
