# M10 report: the live Claude seat

Branch `m10-claude-seat`, from `bk2/workbench` at `v0.9.2`. Date: 2026-11-30. The owner asked to fix the live Claude seat, which failed in M8's one approved canary call (exit 1, cause open). The owner approved two more canary calls in this session (D16), one at a time.

## What was wrong

The app runs the Claude CLI inside a process sandbox that makes everything under `~/.claude` read-only. The CLI renews an expired sign-in by itself, and to do that it takes lock files under `~/.claude`. The sandbox denied them, so a run that started with a token the server considered expired ended in a 401 and exit 1.

Evidence, in order:

1. **No model call.** The app's exact command ran against a local stand-in for the API, with all other network denied. It succeeded end to end (exit 0, reply OK). The flags, the sandbox and the CLI's local writes are fine for a normal call.
2. **No model call.** The stand-in answered 401. The CLI exited 1, the same as the M8 canary.
3. **The CLI's own code** (read from the installed 2.1.330 binary) takes `~/.claude/.oauth_refresh.lock`, its `.owner` record and the legacy `~/.claude.lock` while it renews, and `~/.claude/.storage-write.lock` before it sends the refresh token at all.
4. **Canary call 1 (approved).** `401 OAuth access token has expired`. The kernel log showed `~/.claude/.storage-write.lock` denied. The CLI's code logs "No refresh token was sent" in that case, so the stored sign-in was untouched.
5. **Canary call 2 (approved), after the fix.** Reply OK from `claude-opus-5-5`, 655 tokens, no sandbox denials.

## What changed

| Change | Files |
|---|---|
| The sandbox allows exactly the CLI's sign-in renewal locks: `.oauth_refresh.lock`, `.oauth_refresh.lock.owner`, `.hybrid_oauth_refresh.lock`, `.storage-write.lock` under `~/.claude`, and `~/.claude.lock`. `~/.claude.json`, `.credentials.json`, settings and plugins stay read-only; the tokens stay in the Keychain | `roundtable/live_service.py` |
| A sandbox test on a temporary home: the lock paths are writable, the protected files are not. The old profile fails it (negative control) | `tests/test_live_roundtable.py` |
| The canary also reports the reply's HTTP status and how many hours the sign-in has left | `scripts/claude_canary.py`, `tests/test_claude_canary.py` |

`roundtable/live_service.py` is a hashed Appearance-worker source (see M8), so saved Appearance candidates show as made from an older source.

## Not proven

- **The renewal itself.** Canary call 2 didn't renew: the sign-in end time was the same before and after, and the server accepted the token. So call 1's 401 was the server's view of the token at that moment, and this session didn't see a full renewal under the sandbox. Every lock the CLI takes before sending the refresh token is now allowed.
- **Early renewal.** When the CLI renews before expiry (not after a 401), it may update `~/.claude.json` with account details, which stays read-only. Not tested.
- **The owner's sign-in ends on 2026-12-01 at about 14:42 UTC.** After that the CLI and the app's Claude seat need `claude auth login`, run by the owner.

## Results

| Check | Command | Result |
|---|---|---|
| Python tests | `bash scripts/verify.sh` | 443 tests, pass |
| Swift unit tests | `swift test` | 743 tests, 1 skipped, 0 failures |
| Source preview guards | `bash scripts/test-source-preview-guards.sh` | pass |
| Canary call 1 | `python3 -I -B scripts/claude_canary.py --binary /opt/homebrew/bin/claude --approved-one-call` | 401, store lock denied (before the second fix) |
| Canary call 2 | same | OK, `claude-opus-5-5`, 655 tokens |

No UI suite was rerun: the change is in the Python sandbox profile and the canary, which the fixture-based UI tests don't call.
