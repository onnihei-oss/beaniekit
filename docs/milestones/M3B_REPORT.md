# M3b report: temporary-file cleanup, designed and tested only

Branch `m3b-temp-cleanup`, cut from `bk2/workbench` after the M3 merge (`v0.3.0`). Date: 2026-11-28.
Plan: `docs/readiness/READINESS_REPORT.md` section 5, row M3b (D12), and `docs/GUARDIAN_NEXT_PLAN.md` section 3. Owner decisions: the 2026-11-28 M3b entry in `docs/DECISIONS_AND_OPEN_QUESTIONS.md`, covering all four locations and 7 days untouched.

**Nothing here deletes real files.** The delete function runs only inside a marked test folder. No app button or command-line verb reaches it. Real use needs your separate formal approval under AGENTS rule 4; `docs/TEMP_CLEANUP_SAFETY_CASE.md` is written for that decision.

## What was built

| Part | What it does | Files |
|---|---|---|
| Planner (read only) | Finds items in the five chosen locations, measures size and age, and marks each one "clear" or "held" with plain reasons. The command line has only `plan` | `guardian/temp_cleanup.py` |
| Hold rules | Git work (uncommitted, unpushed, stashed or unreadable), file types the owner makes (per kind), protected names, a change in the last 2 days, a file open in a running process (or `lsof` failing), over 20 GB, unreadable parts | same |
| `clear()` | Permanent delete of approved, still-clear items. Refuses unless the root is a marked `beaniekit-temp-fixture-*` folder in the system temp folder. Checks every id first, re-plans each item before deleting it, never follows symlinks, deletes the resolved path, and writes a receipt line to disk before and after each item | same |
| Tests | 43 tests on fixture folders: every location, every hold rule, every refusal, change-after-plan, symlink safety, partial-failure receipts | `tests/test_temp_cleanup.py` |
| Safety case | What the button would do, the locations, hold rules and delete guards, what is tested, and what approval would still need | `docs/TEMP_CLEANUP_SAFETY_CASE.md` |

A cheaper subagent wrote the engine from a precise brief. I reviewed the delete path line by line and fixed three things before taking it:

1. **The type rule held almost everything.** It applied one source-and-document list to every kind, so all 317 BeanieKit test leftovers (repo copies) and most scratch would have been held forever. Each kind now has its own list.
2. **Stashes and tag commits weren't checked** in the Git rule.
3. **`clear()` deleted the path as planned.** It now resolves the path, refuses a symlink anywhere between the root and the item, and deletes the resolved path.

## Read-only measurements (names and sizes only, 2026-11-28)

| Location | Size |
|---|---|
| BeanieKit test leftovers in `/private/tmp` | 60 GB in 317 folders |
| Claude session scratch | 0.7 GB |
| Codex per-chat work in `~/Documents/Codex` | 5.9 GB in 28 chats, 9 untouched for 7 days |
| Codex runtimes and cache | 2.8 GB |
| Build caches | about 0 |

The planner itself was not run on the real locations; that read is offered to the owner below. `~/.codex/sessions` (chat history) is not on the list.

**Why the test leftovers are 60 GB:** every UI test script makes a `mktemp` workspace with a full app build in it and never removes it. The Workbench suite alone left 59. This is BeanieKit's own mess, made worse by the M1–M3 test runs.

## Results

| Check | Command | Result |
|---|---|---|
| Engine tests | `python3 -B -m unittest tests.test_temp_cleanup` | 43 tests OK |
| Repo gate | `bash scripts/verify.sh` | pass: preflight, manifest, 432 Python tests, 28 scripts `bash -n`, Swift parse |

No Swift or UI code changed in M3b.

## Decided and done the same day

- **The test leftovers.** The owner chose a one-time delete. The planner listed them read-only; Claude deleted the 75 folders it marked clear, re-checking each first. 75 deleted, 0 skipped, 0 failed, 43.2 GB; free space went from 61.1 to 101.5 GiB. 173 near-empty `beaniekit-source-build-*` folders were held, because the name rule matched "source"; that is another real-data finding for the button's name rule. Folders from today's runs were too young to list. Recorded in the decision record.
- **Scripts clean up after themselves.** All 16 UI scripts source `scripts/cleanup_on_pass.sh`. On exit 0 a script removes the one `mktemp` folder it made; on failure it keeps it and prints the path. Only a real `/private/tmp/beaniekit-*` folder is ever removed. Checked by hand (pass removes, fail keeps with the exit code intact, another path is refused) and on three real suites: workspace-switch guards, guardian-batch 1/1 and guardian-lab 3/3. The `beaniekit-*` count was 242 before and after.

## Still the owner's decision

**Formal approval for real use** of "Clear temporary files", after reading `docs/TEMP_CLEANUP_SAFETY_CASE.md`. That covers a real-location entry point behind the app's confirmation, plus a first supervised run on Claude scratch. One refinement first: the name rule should ignore BeanieKit's own folder prefixes.
