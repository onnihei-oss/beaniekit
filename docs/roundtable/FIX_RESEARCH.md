# Roundtable v2 fix pass: research (step 0)

Written 23 Nov 2026 before any code change. Sources: measurements on this Mac (commands below), the code map from three
read-only explorers, official docs (code.claude.com authentication, docs.ollama.com FAQ and API, Apple TN2206/TN3127), and
issue trackers where docs are silent (marked as such).

## 1. In-app Claude seats fail the auth check

**Confirmed root cause: the worker environment, not the Keychain and not a stale binary.**

- There is no `~/.local/bin/claude` on this Mac. `LiveExecutables.discover()` (`LiveRoundtable.swift:120`) picks
  `/opt/homebrew/bin/claude` (Homebrew cask 2.1.330). The other copies are VS Code extension binaries 2.1.325 to 2.1.327.
  All are signed `com.anthropic.claude-code`, team Q6L2SF6YDW, so they share one designated requirement.
- `claude --safe-mode --restricted --setting-sources '' auth status --json` inside the app's exact sandbox profile passes
  for every binary from the Terminal **and** from an app started by `open` (a throwaway osacompile applet, launched the
  way Finder launches BeanieKit): `loggedIn true, authMethod claude.ai, apiProvider firstParty, subscriptionType max`.
- It fails, with exit 1 and a reply present (the owner's symptom), as soon as `USER` or `LOGNAME` is missing:
  `loggedIn false, authMethod none`. HOME alone, HOME+USER, HOME+LOGNAME and HOME+USER+TMPDIR all fail; HOME+USER+LOGNAME
  passes (LOGNAME's value doesn't matter, USER must be the account name). Claude Code looks up its Keychain item by user
  name, so without them it finds nothing and reports signed out. No Keychain dialog is involved.
- The regression came from the M2 gate fix `1c32c1d` (23 Nov 02:30): `TableProviders.swift:406` stopped inheriting the
  app environment and now passes only PATH, HOME and two Python variables to `team_turn.py`. `live.clean_environment()`
  (`live_service.py:77`) copies USER/LOGNAME/TMPDIR only *if present in its own input*, so they vanish. Every live Claude
  run in the build happened before that commit, which is why they passed. Since then **every** Claude table call fails,
  from the app and from `roundtable-live` alike.

**What I'll do differently from the plan:**
- Fix: `clean_environment()` sets `USER` and `LOGNAME` from `pwd.getpwuid(os.getuid())` (the real account, not anything a
  parent passed), keeps TMPDIR/LANG when present. Covers team_turn and api_turn. Swift stays minimal. Regression tests on
  both the Python helper and the Swift request env.
- Discovery still gets the plan's improvement (probe each candidate with the sandboxed check, keep the first that passes,
  persist and show it), because a machine with a logged-out copy earlier in the list would hit it. It is no longer the fix.
- **No token route.** It isn't needed, and third-party reports say `CLAUDE_CODE_OAUTH_TOKEN` makes `auth status` report
  `authMethod: "oauth_token"`, which `check_auth` rejects by design (the plan says stop and ask in that case). One open
  Claude Code issue (#37512) also reports the env token deleting the Keychain login on exit. Not worth the risk.
- Docs: `claude setup-token` makes a one-year subscription token and does not save it. Precedence puts
  `CLAUDE_CODE_OAUTH_TOKEN` above the /login Keychain credential. Neither matters now.

## 2. Code signing and Keychain "Always Allow"

- The dev app is ad-hoc signed (`flags=0x2(adhoc)`, identifier `BeanieKit-5555…`). A legacy-keychain ACL names a trusted app
  by its designated requirement; for ad-hoc code that is the cdhash, which changes every build. So "Always Allow" is lost
  on rebuild (Apple TN2206: self-signed identities work for DR stability; TN3127 for DR contents).
- `security find-identity -v -p codesigning` → **0 valid identities**. The owner has no "BeanieKit Dev" identity yet.
- Plan: `make-dev-app.sh` signs the app (and copies plus signs `roundtable-live`) with "BeanieKit Dev" when present, ad-hoc
  with a printed warning otherwise, and a fixed identifier (`local.beaniekit.sprint0` / `local.beaniekit.roundtable-live`)
  so the DR is `identifier X and certificate leaf = H"…"`, stable across rebuilds.
- Only BeanieKit's own OpenRouter item is affected. When the app creates that item itself ("Connect OpenRouter"), the
  creating app is on its ACL automatically, so no dialog at all while the signature is stable.

## 3. Local models (Ollama)

Measured now: Ollama **0.40.17**, `/api/status` → `cloud.disabled: true` (source "both"; `~/.ollama/server.json` has
`disable_ollama_cloud: true`), so blocker 2 from the build is fixed by the owner. Models (all safetensors, MLX runner):
qwen3.5:35b 20.4 GiB (nvfp4), gemma4:26b 15.0 GiB, qwen3.5:9b 7.1 GiB. Mac: 32 GiB unified memory. Right now about
10–11 GiB is free+inactive and 7.3 GiB is in the compressor.

- **The Private preset cannot work on this Mac as defined**: 35b + 26b = 35.4 GiB of weights alone, more than the Mac.
  And the current `num_ctx` rule (`TableProviders.swift:195`) asks for free+inactive ≥ weights + 6 GiB, i.e. ≥ 26 GiB free
  for the 35b. That is essentially never true, so it throws `localUnavailable`.
- `keep_alive: "30s"` (`TableProviders.swift:225`) keeps the previous model resident while the next seat loads. The FAQ says
  Ollama unloads idle models to make room, but on unified memory it can decide both "fit" and push the Mac into swap.
  `keep_alive: 0` unloads right after the reply (FAQ). Plan: 0 unless every local model of the table fits together with margin.
- MLX and `num_ctx`: docs are silent. Issue trackers report that Ollama's MLX runner ignores per-request `num_ctx` once
  loaded and can load with the architecture's full window (ollama#16219 "MLX/NVFP4 models ignore num_ctx and always load
  with 256K", ollama#18125, and a report on exactly 0.40.17). If true here, the context cache, not the weights, decides
  fit. **Must measure**: load each model once at our num_ctx, read `/api/ps` (`size`, `size_vram`, and `context_length` if
  this version returns it), time the load and the turn, unload. Then set the estimate from measurements, not formulas.
- `/api/show` gives `model_info.<arch>.context_length`, `general.parameter_count` and quantization; no memory figure.
- Fit rule (to confirm by measurement): *hard* limit = Metal's recommended working set (`MTLDevice.recommendedMaxWorkingSetSize`,
  about two thirds to three quarters of RAM) and total RAM minus a reserve. A model over the hard limit is blocked in the
  picker ("needs ~X GB, this Mac can give a model ~Y GB"). A model under the hard limit but over what's free right now gets
  a warning ("close other apps first"), not a block, because macOS will compress or page other apps to make room. Free
  memory = free + inactive + speculative + purgeable pages, as now.
- Readiness: one 3 s fetch per launch, no retry (`TableController.swift:391`, `LocalAI.swift:129`), and any `/api/tags`
  failure labels every model "Not installed" (`TableController.swift:313`). Fix as the plan says (retry with backoff, Check
  again, three distinct reasons).

## 4. Pause, failures, history (workstreams B and D)

- `TableEngine.disposition()` (`TableEngine.swift:373`) pauses only on quotaOrBilling, modelUnavailable, localUnavailable and
  long rate limits; authenticationRejected, timedOut and invalidReply-after-repair fail the run. B adds them to the pause set.
- Drop rule (`canDrop`, `:143`) needs two other drafters and another editor, so "continue without it" is impossible for a
  two-drafter table. B relaxes it to "at least one other drafter and some other editor-eligible seat", keeping review rules.
- Pause button: a cooperative flag the engine checks before each dispatch, so in-flight paid calls finish and are kept.
  No SwiftUI research needed: the engine is already an actor with checkpoints; the view just sets the flag.
- History: runs are already stored per session (`RoundtableStore.tableRunPayloads`, `:1349`); the controller just keeps
  `loaded.last` (`TableController.swift:560`). A run list is a view change, not a storage change.

## Disagreements with the plan, in short

1. The Claude failure is an environment regression, not Keychain or discovery. Fixed in Python; no token route.
2. Private preset must change for 32 GB: one large model plus lenses, or 35b + 9b run strictly one at a time.
3. Memory fit gets a hard block plus a soft warning, not a single "free now" test, because "free now" on macOS is a poor
   predictor (the build's rule blocks the 35b almost always).
