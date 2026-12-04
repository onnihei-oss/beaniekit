# Kickoff K report

Session started 2026-11-23. Owner present for K1 to K6.

## Start of K
- Branch `bk2/workbench` created from `roundtable-v2` (02de870). Handoff pack and run permissions committed as bc31489.
- Preflight checked: 36 GiB free on the data volume, `caffeinate -dimsu` running.

## K1 signing identity
- **Skipped by the owner.** No "BeanieKit Dev" identity exists (`security find-identity -v -p codesigning`: 0 valid identities), so `make-dev-app.sh` keeps signing ad-hoc.
- Consequence for the unattended run: any Keychain item the app reads would prompt again after each rebuild. Rule 8 already forbids Keychain reads at launch and in fixture mode, so new code must not read it at all. Fixture-mode UI tests do not touch the Keychain.

## K2 baseline test scripts (run 21:35 to 23:55, on bc31489, owner at the Mac)
Every script was run once, one after another, from the repo root. Source was unchanged from `roundtable-v2` 02de870 (only `docs/bk2/` and `.claude/settings.json` differ). These results are the baseline: anything that fails here is "failed before the build" and is not a blocker later.

| Script | Exit | Time | Result |
|---|---|---|---|
| `bash scripts/build-mac.sh test` | 0 | 91 s | 683 tests, 1 skipped, 0 failures (same as FIX_REPORT) |
| `python3 -B -m unittest discover -s tests` | 1 | 24 s | 352 tests, 1 error: `test_native_ui_harness…test_restore_fixture_is_separate_with_no_live_routes_or_production_delay` (the known Guardian-fixture error from FIX_REPORT) |
| `test-native-ui.sh` | 0 | 36 min | 19 tests, 1 skipped (test11 by design), 0 failures |
| `test-archive-plans-ui.sh` | 65 | 79 s | 3 of 3 failed: radio button "Selected-folder scan · read only" not found |
| `test-auto-team-ui.sh` | 0 | 6 min | 2 of 2 passed |
| `test-butler-motion.sh` | 0 | 16 s | passed (renderer checks) |
| `test-creative-ui.sh` | 65 | 87 min | 63 tests, 16 failed (3 unexpected); e.g. missing `local-appearance-variant-fixture.json` (3), test04, 13, 22, 24, 32, 39, 41, 42, 43, 47, 48, 57, 62 |
| `test-guardian-batch-ui.sh` | 0 | 42 s | passed (Python part 3 OK, UI 1 passed) |
| `test-guardian-copy-ui.sh` | 65 | 48 s | 3 of 3 failed: same missing radio button as archive-plans |
| `test-guardian-failure-ui.sh` | 65 | 73 s | 3 of 3 failed: XCTAssertTrue on the app element |
| `test-guardian-lab-ui.sh` | 65 | 51 s | 3 of 3 failed: XCTAssertTrue |
| `test-guardian-restore-ui.sh` | 1 | 2 s | did not run: fixture staging refused ("Cannot safely stage restore delay", needle count is not 1) |
| `test-local-history-ui.sh` | 1 | 0 s | did not run: "Unique working-build resource accessor required" (staging needle) |
| `test-source-preview-guards.sh` | 0 | 4 s | passed |
| `test-ui-worker-preview.sh` | 2 | 0 s | did not run: needs a generated UI worker candidate folder as argument (only made by an approved live run) |
| `test-ui-worker-ui.sh` | 65 | 170 s | 1 failed: test01 XCTAssertEqual 3 vs 2 |
| `test-work-preview-guards.sh` | 0 | 34 s | passed |
| `test-workspace-switch-guards.sh` | 0 | 55 s | passed |

Main suites all green apart from the known Python error. Of the 12 extra scripts, 7 have failures or cannot stage today; they are recorded as "failed before the build". Logs: session scratchpad `k2/*.log` (not kept in the repo).

Permission prompts: the native suite ran to the end, so Accessibility and UI-testing access are in place.

Disk: free space fell from 36 GiB to 28 GiB. The K2 run left 24 `/private/tmp/beaniekit-*` folders (6.4 GiB); 311 older ones from earlier runs hold 28.9 GiB. With the owner's yes, all 335 were deleted (no test process running); free space is now 64 GiB.

## K3 design tools
Each tool's public source was read (no downloads at that point) and shown to the owner with its hooks, network use and fit for SwiftUI.

| Tool | Owner's answer | Reason given to the owner |
|---|---|---|
| SwiftUI Pro (twostraws/SwiftUI-Agent-Skill, MIT) | **installed** | one skill, no hooks, no network at use, directly about SwiftUI |
| interface-design (Dammyjay93, MIT) | not installed | general advice, aimed at web dashboards |
| frontend-design (Anthropic, Apache-2.0) | not installed | web/CSS focused |
| XcodeBuildMCP, now MobileBuildMCP (getsentry, MIT) | not installed | `npx` code fetch, Sentry telemetry by default, `.mcp.json` trust prompt; the repo's scripts already build and test |
| Impeccable (pbakaus, Apache-2.0) | not installed | three Claude Code hooks, downloaded binary, telemetry, an Apply path that disables sandboxing; checks are for HTML/CSS |

SwiftUI Pro install: shallow clone into the session scratchpad, commit `f2920b63995263f57b3e198674e89a602efba6d2` (2026-10-26, plugin version 2.0.0). Only the `swiftui-pro/` folder plus the repo's MIT `LICENSE` were copied to `.claude/skills/swiftui-pro/` (17 files, Markdown, YAML and two icons, no executables). No plugin marketplace, no `npx`, no hooks, no `.mcp.json`, `.claude/settings.json` untouched. Note for its use: the skill assumes iOS 27 and Swift 6.4 targets by default but says to respect the project's deployment target; BeanieKit stays on macOS 14.
Undo: `git revert` of the commit "bk2 K: SwiftUI Pro skill".

## K4 engine trial (2026-11-24 00:13, owner at the Mac)
Folder: `~/BeanieKit-backups/engine-trial/2026-11-24-k4/` (outside the repo; `work/notes.md` is the only target). Client: `trial.py` there, Python stdlib only, run by the owner's terminal tab so the owner answers approvals. Protocol log: `trial.jsonl`.

**Result: stopped by the Codex usage limit before the model replied.** No streaming text, no file-change approval, no diff. `notes.md` is unchanged.

What the run did show (Codex CLI 0.171.0, `codex app-server` over stdio, JSON-RPC lines):
- `initialize` → `initialized` → `thread/start` → `turn/start` works. Response times: initialize 0.3 s, thread/start 1.0 s.
- `thread/start` accepts `cwd`, `sandbox: "read-only"`, `approvalPolicy: "untrusted"`, `approvalsReviewer: "user"`, `ephemeral: true`, and echoes them back (`sandbox` comes back as `{"type":"readOnly","networkAccess":false}`).
- Without a `model` field the thread took the model from the owner's `~/.codex/config.toml` (`gpt-6-astra`). The app must always send a model.
- **The thread loaded the owner's global Codex MCP servers** (four Cloudflare servers, which failed on expired OAuth, plus `cua_repl`, `node_repl`, `codex_apps`). A BeanieKit engine must start app-server with its own config (`-c mcp_servers={}` or a separate `CODEX_HOME`) so a Work task never inherits tools the owner did not choose for it.
- The limit arrives as an `error` notification with `codexErrorInfo: "usageLimitExceeded"` and `willRetry: false`, then `turn/completed` with status `failed`, plus `account/rateLimits/updated` and `thread/status/changed` → `systemError`. Machine-readable; no message parsing needed.
- `account/rateLimits/read` (no model call) reports the 5-hour and weekly windows with `usedPercent` and `resetsAt`, `planType: "plus"` and `ordinaryUsageAllowed`. This is a real stored-free source for a "Codex usage" figure later; it is a live call to the provider, so it stays out of this build (rule 7, truth map).
- At 00:14 the weekly window was at 100%, resetting 2026-11-24 17:05 EET; the 5-hour window was at 0%. All models are blocked until then.
- `model/list` (no model call) lists gpt-6.2-sol (default), gpt-6.2-astra, gpt-6.1-terra, gpt-6.1-sol, gpt-6-astra, gpt-6-sol, gpt-6-luna, gpt-5.6-sol/terra/luna.

Still unverified: streaming deltas, the `item/fileChange/requestApproval` round trip, and the diff shape. `trial.py` now passes `-c mcp_servers={}` and a model (default `gpt-6-luna`, the cheapest). The owner can rerun it after 17:05 with `python3 -I ~/BeanieKit-backups/engine-trial/2026-11-24-k4/trial.py`; the build reads `trial.jsonl` again before section 5.

## K5 Max API credit (owner, 2026-11-24)
- The owner signed in to the Anthropic Console, created a key and stored it in the Keychain as generic password service `BeanieKit Anthropic`, account `anthropic` (same naming as `BeanieKit OpenRouter`/`openrouter`). The key never passed through this session.
- Credit: at first the owner did not see it in the Console; a few minutes later the owner confirmed the credits are on the account.
- Not verified by the session: a name-only `security find-generic-password` check was refused by the permission settings, and the session did not retry. Nothing in this build reads the item (rule 8, truth map: Max API credit row is absent).

## K6 summary: what the unattended run takes from kickoff
| Step | Outcome | What it means for sections 1 to 6 |
|---|---|---|
| K1 signing identity | skipped | app stays ad-hoc signed; new code never reads the Keychain (rule 8) |
| K2 baseline scripts | run | baseline recorded above; 7 extra UI scripts already fail or cannot stage and are not blockers |
| K3 design tools | SwiftUI Pro only | use `/swiftui-pro` for S2 to S6 reviews against macOS 14; no other design tool, no MCP |
| K4 engine trial | partial | protocol facts recorded; streaming and approval unverified until the owner reruns after 17:05 |
| K5 Max API credit | key stored, credit confirmed by the owner | nothing in this build reads it |

Disk at the end of K: 64 GiB free. Open points are also in `docs/bk2/DEFERRED.md`.
