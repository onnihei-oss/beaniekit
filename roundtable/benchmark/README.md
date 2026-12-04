# Roundtable benchmark

Runs the arms in `docs/roundtable/PLAN_V3.md` ("Benchmark and kill criteria") over the 24 draft tasks in `tasks/` and computes the automatic measures. Your blind pairwise preference is the primary measure; the runner prepares the pack for it.

This is prototype tooling. Nothing here has been run against real providers in this build.

## The one command for the full benchmark

```
roundtable-live bench --workspace . --tasks roundtable/benchmark/tasks --arms roundtable/benchmark/arms/full.json --out outputs/bench-full
```

(Build it first with `bash scripts/build-mac.sh build`; the binary is `.build/debug/roundtable-live`.)

Owner prerequisites before the full run:

- OpenRouter Keychain access: the key must be readable without a prompt (`roundtable-live` checks it, with a 10 s limit, before any call and exits with guidance if not). Only arms that seat an OpenRouter model (the Balanced and Deep presets) need it.
- Ollama cloud models disabled (no cloud-enabled Ollama seats).
- `claude` and `codex` CLIs logged in; the full set is about 24 tasks x 8 arms (8 tasks twice), so check your weekly quota and pass `--budget-file` to cap calls and OpenRouter dollars (`TableBudget` JSON: `maxClaude`, `maxCodex`, `maxOpenRouterUSD`).

## Options

```
roundtable-live bench --workspace <repo> --tasks <folder> --arms <arms.json> --out <dir>
    [--only T06,T02,T13] [--pilot] (--budget-file <json> | --no-budget) [--no-fetch] [--rerun-changed]

roundtable-live bench --workspace <repo> --tasks <folder> --arms <arms.json> --out <dir> --remeasure [--refetch] [--no-fetch]
```

- A bench run needs `--budget-file` or an explicit `--no-budget`. Before the first call it prints a worst-case preflight per arm and in total (calls per provider, OpenRouter dollars from registry prices; repairs, challenge rounds and fix passes included; runTwice tasks counted twice when the arms file repeats). A fuse arm counts only its edit, audit and fix calls, but its dollars are the base table's worst case (an upper bound).
- `--remeasure` makes no model call: it recomputes flaws, constraints, words and citations from the stored `<arm>.md` documents, keeps the stored call accounting, and rewrites the json, `RESULTS.md` and the blind pack. It reads output folders written by earlier versions. Citations reuse stored fetch results (`<out>/fetch-cache/`, and the statuses in old json files) unless `--refetch`, which fetches each URL once; old results hold no page text, so their quotes are only checked after a `--refetch`.

- `--pilot` runs only tasks with `"pilot": true` (T02, T06, T09, T13, T19, T21); `--only` overrides it.
- `--no-fetch` skips citation checks (URLs are counted, not fetched).
- Resumable: a task x arm whose `<arm>.md` and a complete `<arm>.json` exist is skipped. Rerun the same command after a stop.
- Each `<arm>.json` stores a fingerprint (sha256 of the task file bytes plus the arm config; a fuse arm also covers the arm it forks). If either changed since the pair ran, the resume reports it, keeps the old result and lists it in `RESULTS.md`; `--rerun-changed` reruns those pairs.
- A budget refusal (`buildBudget`) or a rate limit stops the whole bench cleanly: results so far are written and the pairs not run are listed in `RESULTS.md`. A table run stopped mid-way is written as `<arm>.json` with state `stopped` (the partial run and its calls); the next invocation resumes that checkpointed run instead of planning again.
- A `modelUnavailable`, `localUnavailable` or `quotaOrBilling` pause or error disables that arm for the rest of the invocation (recorded in `RESULTS.md`); its remaining pairs are listed as not run. Direct-arm errors are written as a `failed` json with the calls made and the error code, and show as failed in `RESULTS.md`.

Arm sets in `arms/`:

- `pilot.json`: Solo, Self-refine (gpt-6.2-astra), Balanced preset, Balanced fuse. Needs OpenRouter.
- `pilot-subscription.json`: Solo and Self-refine on gpt-6.2-sol (PLAN_V3 names gpt-6.2-astra / Fable for the baselines; sol was chosen to save subscription budget, noted in the file), Balanced-sub (opus + sol + haiku, same-family allowed, one challenge round, auditors sol then sonnet) and its fuse fork. Claude and Codex only.
- `full.json`: Solo, Self-refine, Best-of-3, Three lenses (gpt-6.2-astra), Duo (opus + sol, sonnet editor), Balanced, Fuse, Deep. `"repeat": true` runs the eight `runTwice` tasks twice (`<arm>-r2`).

Arm kinds: `solo`, `selfRefine`, `bestOf3`, `threeLenses`, `duo`, `table` (a `preset` tier or explicit `drafters`/`editors`/`auditors`), `deep`, and `fuse` (`"of": "<table arm id>"`). Solo is one call. Self-refine is three steps: the draft (reused from the Solo arm of the same model when listed), a critique call, then a revise call given draft and critique. Best-of-3 is three drafts and one more call in which the same model picks the best and polishes it (no cross-review). A fuse arm forks the base arm's run (same drafts, reviews, gate and challenge; only Edit, Audit and Fix are redone with `combine = fuse`); only the base's draft, review and challenge calls are copied as reused, so the fork's own calls, dollars and seconds are incremental, and the measures also give standalone totals (own + reused). In brainstorm the default is already fuse, so that pair is skipped.

## Output (`--out`)

- `<task>/<arm>.md`: the final document, without receipt or claim marks, so it does not name the arm.
- `<task>/<arm>.json`: state (`complete`, `failed`, `stopped`), document, measures, calls, error code, fingerprint and (table arms) the full `TableRun`.
- `results.json`, `RESULTS.md`: per task x arm table (calls, tokens, dollars and seconds with `(alone N)` standalone totals), per-arm averages, run-to-run variation (mean absolute difference between run 1 and run 2 of the runTwice tasks), changed pairs, disabled arms and not-run pairs.
- `fetch-cache/`: stored citation fetch results.
- `blind-pairs.md`: your blind pack. Each pair compares the reference arm (`reference` in the arms file) with one other arm for one task, X and Y in random order. The pair id (`P-<hex>`), the X/Y orientation and the order of pairs come from a hash of (seed, task, reference arm, other arm), so adding or dropping an arm never renumbers or flips another pair. Both documents are stripped of source tags (`[B.3]`, `[A.1, B.2]`), claim refs, margin-note ref labels, the receipt and claim marks, and shown in one skeleton (Answer, Work, Risks, Alternatives, Sources; empty sections omitted), so a table's structure does not give it away. The `<arm>.md` files keep the unstripped documents. Tick X, Y or tie.
- `blind-key.json`: which arm was X and Y; merged across runs, never renumbered. Do not open it before judging.
- `sessions.json`: task to workspace session id; every table run is also saved in that session in the workspace store.

## Measures

Computed, not judged:

- Planted-flaw recall: a flaw is found when at least one of its `detect` entries occurs (case-insensitive) in the final document; an entry is a phrase or an all-of group `{"all": ["...", "..."]}`. Entries name the correction or the specific diagnosis (the corrected number, "not idempotent"), never words of the artefact being reviewed. `BenchTask.load` rejects a task whose detect phrase occurs in its own brief (case-insensitive; a group is rejected when every member does) or equals or contains a `mustMention` value, and review tasks carry no constraint that names a flaw.
- False alarms: `n/a`. A finding that matches no planted flaw cannot be told from a real extra defect without judging, so it is not computed.
- Citations, computed from the document text only and the same way for every arm (table claim sources are not used): **resolve share** = cited http(s) URLs that returned 2xx; **quote share** = for a URL with a quoted string (10 to 300 characters) on the same line (attached to the nearest URL before it, else the first after it), whether the fetched page contains it after tags are stripped and whitespace and case are normalised (an ellipsis splits a quote into parts that must each appear). Fetching: https only, port 443 only, no credentials, the host resolved with `getaddrinfo` and refused if any address is loopback, private, link-local, CGNAT, unique-local, multicast or reserved (numeric shortcuts such as `127.1` or `2130706433` too), the same check on every redirect (3 at most), no cookies, 10 s timeout, 1 MB cap, User-Agent `BeanieKit-bench`. A hostile DNS answer that changes between our lookup and the system's is a residual risk.
- Words: the words of the document the reader gets (the same text for every arm); the claim list and claim marks are not part of any arm's document.
- Constraint checks from each task's `check`, word count, calls per provider (Claude and Codex messages), tokens, OpenRouter dollars, seconds.
