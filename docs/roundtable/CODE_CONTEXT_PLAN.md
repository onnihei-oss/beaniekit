# Plan: code context for the Table

Status: **built in v0.13.0 (M13, 2026-12-01)**; see `docs/milestones/M13_REPORT.md` for what was tested and the one change from this plan (the 200,000-byte limit also covers picked files). Written 2026-12-01 at the owner's request ("yes plan it"), after v0.12.0.
- It was reviewed adversarially against the code by an independent reviewer (Sonnet). Its findings and what changed are listed at the end.
- It comes after the owner's acceptance run (A1). It is its own supervised slice.

## The question

Can a Table review read a codebase? Today, only a little.

**Seats can't open files themselves.**
- Claude seats run with no tools (`--tools ''`, no MCP, `--max-turns 1`, an empty working folder).
- Codex seats run with the shell tool, web search, plugins and image viewing turned off (`roundtable/live_service.py`, `commands` and `codex_flags`).
- OpenRouter calls send no tools (`roundtable/api_turn.py`).
- The `sandbox-exec` profile only blocks writes to settings. It doesn't block reads, so the text-only setup comes from the turned-off tools, not from the sandbox.

**The question is capped at 8 KB** (`TablePlan.maxQuestionBytes`). It becomes the charter's goal, which goes into every call.

**One narrow path exists: Work → "Plan with selected source…"** (`ProjectSourceContext`).
- The owner picks 1–2 files and a line range in each, at most 4 KB in total.
- The app reads each file itself. It accepts regular files only: no symbolic or hard links, up to 128 KB and 8192 lines, checked for changes while it reads.
- It quotes the excerpts, with their SHA-256, into a new session's question.

The goal of this slice is to let the owner share **enough code for a module review** (tens of KB, several files) without giving any seat file access.

## Approach

Keep the seats text-only. **The app reads the files the owner chose, shows the exact text, and puts that same text into the prompts as numbered, quoted, untrusted context.** The provider commands, the sandbox and the Python side stay as they are.

**Why not give seats read access?** That would mean Claude with `--tools Read` limited to a folder, or Codex with its shell tool on.
- The seats would decide what to read, so the owner couldn't see in advance what leaves the Mac.
- Codex's read-only sandbox can read the whole disk.
- Tool turns would break the one-turn design that the engine and its cost estimates rely on.

## What the owner sees

1. **Add code context…** on the Table, under the question. It opens a file picker that allows several files. The owner picks files, never folders.
2. **A Code context sheet** lists each file with:
   - a short label, its path relative to the chosen files' shared parent folder (never the home path);
   - its size and line count;
   - **Whole file** or a line range;
   - a running total against the cap.
3. **Before saving, the sheet shows the exact numbered text** that goes into the prompts, byte for byte.
4. **The sheet names who receives it.** For each seat: the provider (Anthropic, OpenAI, OpenRouter with the model's zero-data-retention status, local) and the China-hosted warning where it applies.
   - It also says that each call's prompt is kept on this Mac in `local-data/roundtable/team-turns/`, and that BeanieKit never deletes those folders.
5. **The cost and size line** shows the added bytes and the estimated extra tokens for the whole run. With an OpenRouter seat, it warns before approval when the context pushes the estimate over the run's cost cap.
6. **The decided result records** which files were shared: label, line range and SHA-256.

## Limits and refusals

**Size: 24,000 bytes of code context per run, up to 8 files** (owner decision 2). That is measured as rendered, with line numbers.

The worst-case edit prompt must stay under 120,000 bytes (`TablePlan.promptEstimate`). It adds up the charter, the context, 8,000 bytes of fixed overhead, 16,000 per drafter and 4,000 per challenge call.
- With an 8 KB plain question (a charter of about 8.5 KB), these fit:
  - every two- and three-seat setup;
  - four seats with no challenge round.
- Four seats with challenge rounds are refused before any call.
- A question made mostly of `constraint:` lines doubles the charter, and then three seats with two challenge rounds are refused too.
- The refusal message names the context size. The tests cover these boundaries.

**Local models:** the cap is 8,000 bytes for any Ollama seat, in any tier.
- A local call takes at most 48 KB, and less at the 8,192-token window that the memory check often picks.
- A 24 KB context would fail every local draft.
- The preflight refuses a setup whose largest local prompt would exceed what that seat's prompt limit allows.

**Reading:** this reuses `SelectedProjectSource`.
- Regular files only: no symbolic links in any path component, no hard links, UTF-8, at most 128 KB per file.
- CR, tab and other control or format characters (BOM, zero-width, bidi) are shown to the owner. The file is refused, or its line endings are normalized only with the owner told. Nothing changes silently.
- The text is read once when the owner adds it, and checked again right before a new run starts.
- **Resume and fork never reread the files.** They use the stored text.

**Secret check (advisory):** refuse a file and name the line for:
- **Names:** `.env*`, `*.pem`, `*.key`, `*.p12`, `id_rsa*`, `id_ed25519*`, anything under `.git`, `.ssh` or `.aws`.
- **Content:**
  - a private-key header;
  - an anchored key or token shape: `sk-[A-Za-z0-9_-]{20,}`, `sk_live_`, `ghp_`, `github_pat_`, `xox[abp]-`, `AKIA[0-9A-Z]{16}`, `AIza[0-9A-Za-z_-]{35}`;
  - a JWT;
  - a URL with a password in it.
- **No redaction**, because a silent edit would make the record lie.
- The check is a safety net only. **The real control is the owner reading the exact text before approving.**

## How it's built

### Core (`Sources/BeanieKitCore`)

- **`TableCodeContext`** (Codable, versioned):
  - entries: label, first and last line, file SHA-256, rendered-text SHA-256, and the rendered text;
  - its own `validate()`, label rules (slashes allowed, no `..`, no leading `/`) and caps.
  - It uses `SelectedProjectSource` only for reading. The `ProjectSourceExcerpt`/`ProjectSourceContext` types are tied to 4 KB, Work and sessions, and are not reused.
- **Renderer:** each line is written as `  <n>| <text>`, between `BEGIN FILE <label> lines a–b` and `END FILE <label>` lines that the app writes.
  - Every source line is indented and numbered, so none can sit at column 0 and forge a boundary or a `DRAFT` header.
  - The existing `TablePrompts.block()` is **not** used. It leaves the first line unindented and turns tabs into spaces.
- **`TablePlan`:**
  - an optional `codeContext`, kept out of the question, so the charter can't lift `constraint:` lines from code and the question's 8 KB cap stays;
  - `promptEstimate` counts the context in every call that carries it, including repairs, which resend the whole prompt.
- **`TableRun`:** an optional `codeContext` field, so older runs still decode.
  - A resume with a different context is refused, as a changed question is today.
  - `TablePlan(fork:)` carries the source run's context into the new run and into its estimate.
  - `TableController`'s resume call passes it through.
- **`TablePreflight.estimate`:** adds the context bytes to each stage that carries it. Today it uses fixed sizes, so it would understate the cost and the cap warning.
- **Which calls get it** (owner decision 3). Recommended: **every call** — draft, review, challenge (gavel), author rebuttal, edit, audit and fix.
  - Today the challenge and rebuttal prompts carry only the contested claim text, not the drafts.
  - Without the code, a reviewer or challenger can't check a line citation, so an invented citation would survive.
  - The cheaper choice: drafts, review, edit, audit and fix get the full context, and the challenge and rebuttal calls get only the line ranges cited in the contested claims.
- **Order:** the context comes after the charter and lens, and before the task instructions. The instructions stay last.
  - The preamble already says context is untrusted data.
  - Quoted code can still try to steer an answer (not a tool, since there are none). That risk is reduced, not removed, and the plan says so.
- **Existing hole, fixed in the same slice:** `TableCharter.make` lifts `constraint:`, `must:` and `don't` lines from the whole question. That includes the code quoted by the Work path today. It will skip lines between `BEGIN QUOTED SOURCE` and `END QUOTED SOURCE`.

### App (`macOS/BeanieKit`)

- **A new Code context sheet and button for the Table.**
  - It uses `ProjectSourceAccess`, the ticket that drops a stale picker result, and a multi-select `NSOpenPanel`.
  - `ProjectSourceContextSheet` is not reused, because it is tied to Work, sessions and two files.
- **Changes to existing screens:** the size, token and recipient lines in the cost row, and the shared-files list in the decided result.
- The Classic shell stays as it is.

### Storage

- Every call's prompt, context included, is written to `local-data/roundtable/team-turns/<run>-<n>/request.json`. That's 2 × calls copies at worst, plus the run record.
- That is local and in the checkout. Rule 4 means no automatic cleanup.
- `docs/STORAGE_SAFETY.md` gets a line saying shared code lives there, and the sheet says so.

## Tests

- **Unit tests (core):**
  - building the context;
  - each refusal: a symbolic link, a hard link, a directory, binary content, over 128 KB, over the cap, the local cap, each name pattern, each content pattern;
  - "task-" and "disk-" are not flagged;
  - a file changed after selection;
  - rendering: a first line reading `END FILE` or `DRAFT C`, CRLF, tabs and a BOM;
  - the preview text equals the prompt text, and its hash matches;
  - prompt estimate boundaries, including a constraint-heavy question;
  - the cost estimate with context;
  - resume and fork keep the context, never reread the files, and refuse a changed one;
  - an old run without the field still decodes;
  - the charter skips quoted-source lines.
- **UI test (Workbench):**
  - a fixture hook supplies files from a temporary folder, because `NSOpenPanel` can't be driven reliably;
  - add context, then check the exact-text preview, the recipients and the size line;
  - run a fake Table, then check the shared-files list.
- **Live:** one Table run on the subscriptions, folder mode on BeanieKit's `roundtable/` folder (approved 2026-12-01).
- **Gate:** `swift test`, `verify.sh`, and the Workbench and native UI suites, each run alone.

## Owner decisions (answered 2026-12-01)

The owner's answers, verbatim: "whole folder, whole project like [a game project] for example", "every call", "do as you recommend and live run it fine".

1. **A whole folder, a whole project.** Folder mode is designed below. Picking single files stays as a second way in.
2. **Cap:** as recommended. 24,000 bytes when you pick files; 64,000 bytes in folder mode, which needs a whole project to fit (see below). Local seats: 8,000 bytes, files only.
3. **Every call sees the code.**
4. **The Work path** stays as it is, apart from the charter fix.
5. **One live run is approved** on the subscriptions. It uses BeanieKit's own `roundtable/` folder in folder mode, so none of the owner's other projects leave the Mac for the test.

## Folder mode: a whole project

A whole project's code is usually far more than one prompt should carry on every call. A mid-size game's scripts alone are often 200 KB to 2 MB. So folder mode sends **the whole project when it fits, and otherwise a map of the whole project plus the files you pick in full.**

**Choosing:** **Add project folder…** opens a picker for one folder. The app lists it itself and never follows links out of it.
- **Skipped folders:** hidden folders (`.git`, `.godot`, `.import`, `.venv`, `.build` and the rest), `node_modules`, `build`, `DerivedData`.
- **Skipped files:** binary files and anything over 128 KB. Files caught by the secret check are listed as left out, with the reason.
- **Walk limits:** at most 5,000 entries, 12 levels deep and 8 MB read. Past that, the walk stops and the sheet says so. Nothing is sent from a partial walk without the owner seeing it.

**Packing (64,000 bytes, rendered with line numbers):**
- **When all the included text fits,** every file goes in full. That's the "whole project" case for small and mid-size codebases.
- **When it doesn't,** the pack starts with a **project map**, capped at 32,000 bytes:
  - every included file's path, size and line count;
  - an outline of its declaration lines with line numbers:
    - GDScript: `class_name`, `extends`, `func`, `signal`, `const`, `@export`;
    - Swift, Python, JS/TS, C#, C/C++: types and functions;
    - Markdown: headings;
    - anything else: the path only.

  If the map is over its cap, every outline is first trimmed to fewer lines (40 down to 3, type declarations kept ahead of members, and the file's head says "outline trimmed to N of M lines"). Only if even 3 lines per file do not fit are outlines dropped, largest file first; the paths always stay.
- Then **the files the owner ticks, in full,** up to the remaining budget. The sheet suggests nothing on its own (no automatic choice). It shows sizes, so the owner can see what fits.
- **Seats are told plainly** which files they see in full and which only as outline. A claim about outlined code must say it is from the outline.

**The owner sees** the whole pack text, a search field, the list of what was left out and why, the recipients, and the token estimate, before approving.

**Prompt limit:** a run with folder context may use up to 200,000 bytes per prompt (today 120,000).
- That's only for Claude, Codex and OpenRouter seats whose registry context window is at least 200k tokens.
- `api_turn.py` raises its own 120,000-byte check to match.
- With an 8.5 KB charter and 64 KB of context, every setup fits: four seats with two challenge rounds come to about 177 KB.
- Local seats are refused in folder mode.

**Tokens:** 64 KB is about 16–20k tokens per call.
- A Fast two-seat run (about 7 calls) adds about 130k input tokens.
- A Deep four-seat run with challenge rounds (30+ calls) adds about 600k.
- On a subscription that can reach a usage limit. The run then pauses as it already does, and resumes later.
- The cost line says this before approval.

**Storage:** each call's prompt, pack included, is written to `team-turns/`, so a long run keeps many copies of the pack. This is local, and rule 4 means no automatic cleanup. The sheet says so.

**Tests added for folder mode:**
- a symbolic link out of the folder is not followed;
- skipped folders and binaries are left out;
- the walk limits;
- whole-fit versus map packing;
- map truncation order;
- GDScript and Swift outlines;
- the 200,000-byte limit only with eligible seats;
- local seats are refused;
- `api_turn.py` accepts the larger prompt only up to its new limit.

## Out of scope

- Seats reading files themselves, or any tool access.
- **Whole-repository review of projects too big for the map plus picked files.** For that, run Claude Code or Codex in the repo, and bring the disputed findings to the Table.
- Automatic file choice, embeddings or search.

## Review of this plan (2026-12-01)

An independent Sonnet reviewer checked the first draft against the code. It had no access to my reasoning. I checked its main findings myself in `TablePrompts.swift`, `TablePreflight.swift` and `TableProviders.swift`.

**Changes since the first draft:**
1. **Blocker, fixed:** `block()` left the first quoted line at column 0 and changed tabs, so a file could forge `END FILE`, and the prompt wouldn't match the preview. Now: a numbered renderer, and the preview shows exactly the prompt text.
2. **Which calls see the code:** the challenge and rebuttal prompts get no drafts, so citations couldn't be checked. The default is now every call.
3. **Cost:** `TablePreflight.estimate` uses fixed sizes, and repairs resend the whole prompt. Both are now in the plan.
4. **Local models:** a 48 KB prompt limit, and a smaller window at an 8K context. Local seats now have an 8,000-byte cap.
5. **Storage:** every prompt is kept in `team-turns/`. The plan now says so, and so will the sheet.
6. **Size numbers:** they hold for a plain 8 KB question. A constraint-heavy charter changes them, so it's tested at the boundaries.
7. **Reuse claims were partly wrong:**
   - The excerpt type caps at 4 KB and allows no slashes in labels.
   - The sheet is tied to Work.
   - Nothing uses security-scoped access.
   - Hard links are refused.
   
   Now only `SelectedProjectSource` and `ProjectSourceAccess` are reused.
8. **Resume and fork** carry the stored context and never reread the files.
9. **The old Work path can plant charter constraints from quoted code.** It's fixed in this slice.
10. **The sheet names who receives the code**, with zero-data-retention status.
11. **Secret patterns** are anchored and extended, and called advisory.
12. **The answer-steering risk** is stated, and the instructions stay after the context.

**Claims the reviewer confirmed:** the seat flags, OpenRouter sends no tools, the 8,192 and 120,000 limits, the charter in every prompt, refusing a resume with a changed question, Ollama's `truncate: false`, the cost-cap defaults, and the Work path limits. It found no conflict with AGENTS.md rules 4–6.
