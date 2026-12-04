# M13 report: code context for the Table

Branch `m13-code-context`, from `bk2/workbench` at `76800c2`. Date: 2026-12-01. Built from `docs/roundtable/CODE_CONTEXT_PLAN.md` and the owner's answers of 2026-12-01 ("whole folder, whole project", "every call", "do as you recommend and live run it fine").

## What the owner gets

- **On the Table, under the question:** "Code context: none", with **Add code context…** (up to 8 files) and **Add project folder…** (one folder). After use: the summary, **Review…** and **Remove**.
- **The Code context sheet** shows:
  - the files: in files mode, each with its size, lines, Whole file or a line range, and Remove; in folder mode, whether the whole project fits, or a project map with an **In full** tick per file and each file's size as sent;
  - what was left out and why (links not followed, skipped folders, hidden files, binary types, over 128 KB, not UTF-8, the secret check by name or by line);
  - the size against the cap, the tokens per call and for the run, and the prompt limit for this table;
  - who receives it: Anthropic and OpenAI subscriptions, OpenRouter with zero-data-retention status and the China warning, or "this Mac" for local;
  - that prompts are kept in `local-data/roundtable/team-turns/` and never deleted by BeanieKit;
  - **the exact text sent with every call**, with a search field and the pack's SHA-256.
- **The approval sheet** names the context. The preflight line adds "code context ~Nk tokens per call", and the cost and cap warnings count it.
- **The result** lists the shared files (label, line range, SHA-256, pack SHA-256). A confirmed decision records the same lines, and the Markdown export prints them.

## How it works

- `TableCodeContext` (core) holds the entries (label, range, file SHA-256, rendered SHA-256, rendered text, notes), the optional project map, and what was left out. `text` composes the pack, and that one string is both the preview and the prompt block.
- **Renderer:** `BEGIN FILE <label> · lines a–b of n · sha256 <16>`, then every line as `  <n>| <text>`, then `END FILE <label>`. Tabs and every other character are kept. No source line can start at column 0. `validate()` rejects a stored entry whose shape or hash changed. `TablePrompts.block()` is not used.
- **Reading** reuses `SelectedProjectSource`: regular files, no links in any component, no hard links, UTF-8, at most 128 KB and 8,192 lines.
  - A leading BOM is removed and CRLF becomes LF; both are listed as notes.
  - A lone CR, control characters, and invisible format or direction characters refuse the file and name the line. Zero-width joiners are allowed.
- **Secret check (advisory, no redaction):**
  - names: `.env*` and `*.env`, key and keystore files, Terraform state and variables, SSH key names, `.npmrc`, `.netrc` and `.pypirc`, anything under `.git`, `.ssh` or `.aws`;
  - anchored content patterns: private keys, `sk-` keys with a digit, Stripe, GitHub, Slack, AWS and Google keys, JWTs, and URLs with a password.
  - `task-…` and `disk-…` words and CSS class names are not flagged.
- **Folder mode:**
  - `TableFolderScan.walk` lists the picked folder itself. It checks `isSymbolicLink` first and never descends into a link.
  - It skips hidden folders, `node_modules`, `build` and `DerivedData`, and stops at 5,000 entries, 12 levels or 8 MB read. The pack says when it stopped.
  - `pack(picks:)` sends the whole project when it fits 64,000 bytes. Otherwise it sends a map of at most 32,000 bytes (paths, sizes, numbered outline lines for GDScript, Swift, Python, JS/TS, C#, C-family and Markdown; outlines dropped from the largest files first) plus the ticked files.
  - Files are rendered and outlined once at scan time.
- **Every call carries the pack:** draft, review, gavel, author rebuttal, edit, audit and fix. It sits after the charter and lens and before the stage's instructions. A repair resends the whole prompt. The question and charter never contain the code.
- **`TablePlan`** takes `codeContext` and `contextWindows`.
  - A resume with a different context is refused.
  - A fork carries the source run's stored context.
  - `promptEstimate` adds the context to the edit and fix estimates. `TablePreflight.estimate(contextBytes:)` adds it to every call.
- **`TableRun`** has optional `codeContext` and `contextWindows`, so old runs still decode.
  - A resume or fork reuses the stored text and the recorded windows, and never rereads the files.
  - The controller checks the files again right before a new run. A changed file stops it before any call.
- **Charter fix:** `TableCharter.make` skips the Work path's quoted excerpts. It counts the excerpt's lines from its `SOURCE … lines a–b` header, so a quoted `END QUOTED SOURCE` line can't end the quote early. A `BEGIN QUOTED SOURCE` without that header is ordinary text.
- **`roundtable-live`:** `run --code-folder <folder> [--code-full a,b]`, plus `code-pack`, which writes the exact pack and makes no call.

## One change from the plan

**The 200,000-byte prompt limit applies to any code context, not only folder mode.** It still applies only when every seat's window is at least 200k tokens.
- The plan's size table counted the edit prompt. It missed the fix prompt: the drafts, the 40 KB prior edit, the findings and the context. That prompt is the larger one.
- With 24 KB of picked code, every table of three or more seats, the default Balanced table included, came out over 120,000 bytes.
- Without code context, and with any seat of unknown or smaller window, the limit stays 120,000. That includes OpenRouter models the registry has no window for, and local seats.
- Claude and Codex subscription models are stored with window 0 in the seed roster. They count as 200k, which is an assumption about their current windows.
- The decision record has a dated note.

## Review

An independent read-only reviewer (Sonnet), not shown my reasoning, found no high-severity defects. It confirmed:
- no forged boundaries;
- the pack appears once per prompt, with preview equal to prompt;
- the walk never follows a link;
- the Python limits are consistent.

Fixed from its findings:
- Resume and fork now keep the run's recorded windows. Before, a resume with no registry loaded could drop to 120,000 bytes.
- The sheet's per-render cost on large folders.
- One odd path name could fail the whole folder pack.
- The unheadered quote case in the charter.
- Sheet state across a removed context or a new session, and a silent failure on Use.
- Secret-pattern gaps and the `sk-` false positive on CSS names.
- Zero-width joiners in text.
- `wholeFits` read a failed pack as fitting.
- The record list was cut at 60 files with no "and N more" line.
- A Table-specific message for a changed file.

Not fixed, kept as risks below: a worst-case local-prompt estimate (finding 8), and the main-thread recheck.

**The live run found a defect in this change.** `api_turn.py`'s worker read at most 400,000 characters of the JSON request from stdin. A 200,000-byte prompt, once `json.dumps` escapes it, can be longer, and the request would have been refused as `requestRejected`.
- The read bound is now derived from the limits: 6 × (200,000 + 4,000) + 20,000 characters.
- A test sends a maximal escaped request through `main()`.

**The UI tests found two sheet faults, both fixed:**
- **Return shared the code.** "Use this context" had the Return shortcut, so Return in a line-range field used the context. It now needs a click.
- **Wrong identifiers.** The sheet's identifier sat on its container, which replaced the identifiers of its keys and scroll view. It now sits on the title.

## Live run (approved: one, subscriptions only, BeanieKit's own `roundtable/`)

Evidence: `qa/live-evidence/m13-code-context-*` (console, setup, brief, the exact pack, the run JSON and its Markdown).

- **Engine and providers:** the app's own, through `roundtable-live`. Seats: `claude-opus-5-5` (drafter, editor) and `gpt-6.2-sol` (drafter, auditor). A budget file capped the run at 8 Claude and 8 Codex calls and $0 OpenRouter.
- **Two setup files were refused before any call** by setup validation (two-seat tables need a fixed editor and have no challenge round). The budget counters stayed at 0.
- **Pack:** folder mode, a map of all 34 files plus `api_turn.py` and `team_turn.py` in full. 43,161 bytes, about 12.3k tokens per call, nothing left out. Prompt limit 200,000 bytes; worst-case edit estimate 127,767 bytes.
- **Result:** 6 calls (Claude 3, Codex 3), 147,664 tokens, $0, 245 s. Inputs were 19k–28k tokens per call.
  - The stored edit request (`team-turns/<run>-4/request.json`, 64,539 bytes) contains the exact approved pack exactly once.
- **The audit paused with `outputLimit`.** Codex's audit reply went over the audit's existing 4,000-byte bound. The same run was resumed with `--choice drop` (the auditor role only, code checks instead). It completed with no further call, using the stored pack and windows.
- **The edited review** has 17 claims and 106 `file:line` citations. Its top finding was the `api_turn.py` stdin bound above, confirmed and fixed.
  - Its other findings are about existing code in those workers. They are unverified model claims, left for a follow-up.

## Tests

| Check | Command | Result |
|---|---|---|
| Unit tests | `swift test` | 781 tests, 1 skipped, 0 failures |
| New unit tests | `swift test --filter TableCodeContext` | 24 tests (23 core + 1 controller), 0 failures |
| Python | in `verify.sh` (`python3 -B -m unittest discover -s tests`) | 445 tests, OK |
| Verify | `bash scripts/verify.sh` | exit 0 |
| Workbench UI | `BEANIEKIT_KEEP_WORKSPACE=1 caffeinate -dimsu bash scripts/test-workbench-ui.sh` | 25 tests, 0 failures |
| Native UI | `caffeinate -dimsu bash scripts/test-native-ui.sh` | 19 tests, 1 skipped, 0 failures (second full run; see below) |

Every UI suite ran alone on an unlocked screen. The first full native run had one failure, test05 (a Classic decision test this change doesn't touch). XCTest found no hit point for the Roundtable scroll view, which sat at the window position the previous suite left. That test passed alone, and a second full native run passed with no failures.

New unit tests (`tests/BeanieKitCoreTests/TableCodeContextTests.swift`):
- **Building and rendering:**
  - the numbered text, hashes and relative labels;
  - no forged `END FILE`, `DRAFT C`, refs or `END CODE CONTEXT`;
  - a tampered record is refused;
  - CRLF and BOM;
  - hidden characters, with joiners allowed.
- **Refusals:**
  - links, hard links, directories, binary and over 128 KB;
  - more than 8 files, over 24,000 bytes, the local cap and folder mode with local seats;
  - each name and content pattern, with `task-`/`disk-` and CSS not flagged;
  - a file changed after selection.
- **Every call carries the exact preview once,** including the repair, gavel, rebuttal and fix, after the charter and before the instructions.
- **Limits:**
  - the prompt-estimate boundaries at 120,000 and 200,000, including a constraint-heavy question;
  - 200,000 only with large-window seats;
  - the preflight counting the context in every call, and the cap warning.
- **Resume and fork:**
  - with the files deleted, a changed or missing context is refused;
  - the recorded windows are kept without a registry;
  - old runs decode;
  - the decision records the shared files.
- **The charter** skips quoted lines, including CRLF and a forged end line.
- **Folder mode:**
  - links not followed, and the skip reasons;
  - an odd name doesn't fail the pack;
  - the walk limits;
  - whole versus map packing;
  - map truncation order;
  - outlines.
- **Controller:** a changed file stops the run before any call. The run keeps the context.

Python:
- `test_api_turn`: the 200,000 limit, the 480,000 request file, and the worker reading a maximal escaped request whole.
- `test_team_turn`: the version 2 limit is 200,000.
- `test_team_turn_argv`: the old 120,000 and 260,000 bounds were moved to the new ones.

UI (`tests/NativeUI/WorkbenchRoundtableTests.swift`, fixture folder hook `BEANIEKIT_FIXTURE_CODE_CONTEXT=1`):
- **test08:** folder pack text, left-out reasons, recipients, size and storage lines, search, Use, the preflight line, approval, a fixture run, and the shared-files list.
- **test09:** picked files, a line range narrowing the exact text, Use, Review and Remove.

## Changed files

- **Core:**
  - new `Sources/BeanieKitCore/TableCodeContext.swift`;
  - `TableProtocol.swift` (charter, plan, run), `TablePrompts.swift`, `TableEngine.swift`, `TablePreflight.swift`, `TableController.swift`, `TableProviders.swift`, `TableRoundtableService.swift`;
  - `RoundtableDecision.swift`, `RoundtableLibrary.swift`, `RoundtableMarkdown.swift`, `ProjectSourceContext.swift` (`hasByteOrderMark`), `BenchRunner.swift`.
- **App:** new `macOS/BeanieKit/TableCodeContextSheet.swift`; `BKRoundtableTable.swift`, `BKRoundtableResult.swift`, `TableView.swift`; `macOS/RoundtableLive/main.swift`.
- **Python:** `roundtable/api_turn.py`, `roundtable/team_turn.py`.
- **Tests:** the files above.
- **Docs:** `docs/STORAGE_SAFETY.md`, `docs/DECISIONS_AND_OPEN_QUESTIONS.md`, `docs/FEATURE_STATUS.md`, `docs/roundtable/CODE_CONTEXT_PLAN.md`, this report, `CHANGELOG.md`, `PACKAGE_MANIFEST.json`.

## Risks and open items

- **Audit reply bound (addressed in v0.13.1).** The audit reply was capped at 4,000 bytes, and a thorough auditor went over it live. With code context it is now 12,000 bytes, the prompt states the limit, and OpenRouter audits get 4,000 output tokens. Not re-run live.
- **Local seats:** the plan's worst-case local-prompt check is not built.
  - With context, a local editor's worst case passes the 48 KB local limit for almost any table, so a strict check would refuse every Private-tier run that has context.
  - Today a local call that is too large fails at call time with `promptTooLarge` and pauses the run. Local calls are free, but in a mixed table, cloud calls may already have run.
- **Subscription windows.** Claude and Codex seats are assumed to have 200k-token windows. The registry stores 0 for them.
- **Recheck before a new run** reads every included file again on the main thread (at most 8 MB). In an active project, a changed log or save file stops the run, and the owner re-adds the context.
- **Storage.** Every call's prompt, pack included, stays in `team-turns/`; there is no cleanup (rule 4).
- **Answer steering.** Quoted code can still try to steer an answer. The risk is reduced (no tools, untrusted-data preamble, instructions last), not removed.
- **Live findings.** The live review's other findings about the existing turn workers are model claims, not verified here.
- **Workspace records.** The live run's session, run and `team-turns/` records stay in this worktree's ignored `local-data/`. That includes two empty "Live check" sessions from the refused setup attempts.
