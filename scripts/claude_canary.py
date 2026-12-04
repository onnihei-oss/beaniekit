#!/usr/bin/env python3
"""One tiny live Claude subscription call through BeanieKit's exact command (M8, owner decision D16).

It checks that the app's real `--print` call still signs in with the subscription. Claude's docs say `--bare`
will become the default for `-p`, and bare mode reads no OAuth or keychain login, so the separate
`auth status` check alone would not notice that change.

Refuses to run without --approved-one-call. Prints one JSON summary: CLI version, sign-in check, whether
the reply was "OK", model and token counts. No prompt, reply text beyond that check, credential or CLI
diagnostic text is printed."""
import argparse
import datetime
import json
import os
from pathlib import Path
import pwd
import re
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "roundtable"))
import live_service as live

PROMPT = "Reply with the single word OK and nothing else."


def canary(binary, runner=live.bounded_process):
    home = Path(pwd.getpwuid(os.getuid()).pw_dir).resolve()
    env = live.clean_environment()
    summary = {"binary": binary.replace(str(home), "~"), "version": None, "signedIn": False,
               "plan": None, "callOk": False, "replyIsOk": False, "model": None, "tokens": None, "error": None,
               "cliError": None, "apiErrorStatus": None, "loginEndsInHours": None}
    with tempfile.TemporaryDirectory(prefix="claude-canary-") as folder:
        runtime = Path(folder) / "runtime"
        runtime.mkdir(mode=0o700)
        auth, run = live.commands("claude", binary, runtime, live.sandbox_profile(home))
        version = runner(auth[:4] + ["--version"], "", folder, env, 15)
        found = re.search(r"\d+(?:\.\d+){1,3}", version.get("stdout") or "") if isinstance(version, dict) else None
        summary["version"] = found.group(0) if found else None
        try:
            status = runner(auth, "", folder, env, 20)
            live.check_auth("claude", status)
            summary["signedIn"] = True
            signed = json.loads(status["stdout"])
            summary["plan"] = signed.get("subscriptionType")
            summary["loginEndsInHours"] = hours_left(signed.get("loginExpiresAt"))
            raw = runner(run, PROMPT, folder, env, 120)
            summary["cliError"] = cli_error(raw, home)
            summary["apiErrorStatus"] = api_error_status(raw)
            reply = live.parse_reply("claude", raw)
            summary["callOk"] = True
            summary["replyIsOk"] = reply["response"].strip().strip(".!").upper() == "OK"
            summary["model"] = reply["model"]
            summary["tokens"] = reply["tokens"]
        except (live.LiveError, ValueError, KeyError, TypeError) as error:
            summary["error"] = str(error)[:200]
    return summary


def hours_left(stamp, now=None):
    """Hours until the CLI's sign-in ends (negative once it has ended), to one decimal; None if unreadable."""
    try:
        end = datetime.datetime.fromisoformat(str(stamp).replace("Z", "+00:00"))
        now = now or datetime.datetime.now(datetime.timezone.utc)
        return round((end - now).total_seconds() / 3600, 1)
    except (ValueError, TypeError):
        return None


def api_error_status(raw):
    """The HTTP status of a failed reply (for example 401 for an expired sign-in), else None."""
    try:
        data = json.loads(raw.get("stdout") or "")
        status = data.get("api_error_status") if isinstance(data, dict) and data.get("is_error") else None
        return status if isinstance(status, int) else None
    except (ValueError, AttributeError):
        return None


def cli_error(raw, home):
    """When the call failed: the CLI's own error line (the JSON `result` of an error reply, else the first
    stderr line), with the home path and e-mail addresses removed, at most 200 characters. None on success."""
    if not isinstance(raw, dict) or raw.get("state") == "succeeded":
        return None
    text = ""
    try:
        data = json.loads(raw.get("stdout") or "")
        if isinstance(data, dict) and data.get("is_error"):
            text = str(data.get("result") or data.get("subtype") or "")
    except ValueError:
        pass
    if not text:
        lines = [line for line in (raw.get("stderr") or "").splitlines() if line.strip()]
        text = lines[0] if lines else ""
    text = text.replace(str(home), "~")
    text = re.sub(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+", "<email>", text)
    return text[:200] or None


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--binary", required=True)
    parser.add_argument("--approved-one-call", action="store_true",
                        help="the owner approved this one live call (D16); without it nothing runs")
    args = parser.parse_args(argv)
    if not args.approved_one_call:
        print(json.dumps({"error": "Not run: pass --approved-one-call only with the owner's approval."}))
        return 2
    print(json.dumps(canary(args.binary), sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
