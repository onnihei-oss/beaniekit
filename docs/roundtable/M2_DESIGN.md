# Roundtable v2 — M2 design (providers, costs and limits)

Builds on M1 (`TableCalling`, `TableEngine`, `team_turn.py` request v2). PLAN_V3 "Seats and
models", "Money and usage" and Roadmap M2 are the spec. Facts checked 22 Nov against
OpenRouter's docs (provider routing, ZDR, usage accounting, limits, batch).

## 1. `roundtable/api_turn.py` (OpenRouter, stdlib only)

Same contract as `team_turn.py`: `--request <file> --approved-sha256 <hex>`, digest check,
`consumed` marker with `O_EXCL`, reply written atomically to `reply.json`, a bounded
status line on stdout, sanitised `errorCode` on failure, no retry, no fallback model.

- Request v1: `{version:1, provider:"openrouter", model, prompt, timeout ≤ 600, effort, maxReplyBytes ≤ 40000, sessionID, zdr: bool, maxOutputTokens}`.
  Model must match `vendor/model` (lowercase, digits, `._-`, one slash) and must not contain `:free`.
- The key arrives only in the environment variable `BEANIEKIT_OPENROUTER_KEY` of this one
  child process (Swift reads Keychain service "BeanieKit OpenRouter", account "openrouter",
  via the Security framework). It is never written to disk, request files, replies, logs or
  error text. The parent removes it from its own environment before writing anything.
- The HTTP work runs in a child `sandbox-exec -p <live.sandbox_profile(home)> python3 -I -B api_turn.py --worker`
  (request on stdin, key in env, clean environment otherwise), so the network call sits
  under the same profile as the CLIs.
- **Auth check per turn:** `GET https://openrouter.ai/api/v1/key` before the call. Must be
  200 with `data.is_free_tier == false`; records `limit_remaining` and `usage_monthly`
  (numbers only) for the monthly guard. Failure ⇒ `authenticationRejected`, no model call.
- **Call:** `POST https://openrouter.ai/api/v1/chat/completions` with
  `{model, messages:[{role:"system", content: rules}, {role:"user", content: prompt}], max_tokens, reasoning:{effort}, session_id, provider:{data_collection:"deny", zdr: <registry>, allow_fallbacks:true, require_parameters:false}}`.
  Per OpenRouter, request-level `zdr`/`data_collection` can only tighten the account setting
  (account no-training setting stays the authority).
- **Reply:** `choices[0].message.content`, `model`, `usage.prompt_tokens`, `usage.completion_tokens`,
  `usage.completion_tokens_details.reasoning_tokens`, `usage.prompt_tokens_details.cached_tokens`,
  `usage.cost` (credits = USD). Missing `usage.cost` ⇒ `usageUnknown`.
- **Errors → codes:** 402 ⇒ `quotaOrBilling` (credit exhausted); 403 ⇒ `quotaOrBilling` (key/
  guardrail budget); 429 ⇒ `rateLimited` with `retryAfterSeconds` from `Retry-After`
  (bounded 0…86400); 401 ⇒ `accessRejected`; 404 / "no endpoints" ⇒ `modelUnavailable`;
  timeout ⇒ `timedOut`; other ⇒ `providerRejected`. Error bodies are never copied out.

## 2. Swift providers

- `OpenRouterKeychain.read() -> String?` (Security framework, `kSecClassGenericPassword`).
  Never logged; tests inject a fake reader.
- `TableCallClient: TableCalling` routes by `TableProvider`: claude/codex → team_turn v2
  (Fable allowed for table seats only), openrouter → api_turn, ollama → `LocalTableTurn`.
- `TableSeat` OpenRouter ids must be in the registry allowlist with status `seated` or
  `candidate`, privacy class `noTraining`, and no `:free`.

## 3. Model registry (`ModelRegistry.swift`, app-level SQLite)

File `~/Library/Application Support/BeanieKit/roundtable-registry.sqlite` (tests: temp dir).
Table `models(id PK, provider, family, region, privacy_class, strength, prompt_usd_per_mtok,
completion_usd_per_mtok, context_tokens, zdr INTEGER, china_hosted INTEGER, status, updated_at,
previous_prompt_usd, previous_completion_usd)`. Seeded from the PLAN_V3 roster. Weekly refresh
(only when the Roundtable opens and the last refresh is > 7 days old, or on a button) from the
public `GET /api/v1/models` and `GET /api/v1/endpoints/zdr` (no key needed) and from
`~/.codex/models_cache.json`. Price jumps > 50 % on seated models are flagged; new models
enter as `candidate` only.

## 4. Usage ledger and preflight

- Ledger table `usage(run_id, call_index, provider, model, input_tokens, output_tokens,
  cost_usd, at)` in the same app-level database; monthly OpenRouter sum for the guard.
- `TablePreflight.estimate(setup, registry, ledger)` → per-seat estimates (tokens by stage ×
  price at that effort; reasoning tokens billed as output), Claude messages, Codex messages
  per model, OpenRouter dollars, China-hosted count. Line format:
  `Balanced · 3 seats · ~4 Claude + 3 Codex messages · OpenRouter ~$0.15 · 1 China-hosted seat`.
- Per-run caps (editable): Fast $0.05, Balanced $0.40, Deep $1.50. The engine stops before a
  call whose estimated cost would pass the cap (estimate = that call's worst case).
- Monthly guard: warn when the run's estimate is > 30 % of the month's remaining credit
  (`limit_remaining` from the last auth check, else $10 − ledger month sum).

## 5. Pause-and-ask

`TableCallError` codes `quotaOrBilling`, `rateLimited` (retry-after > 60 s or absent),
`modelUnavailable`, Claude `api_error_status` 429/402 (already mapped to `quotaOrBilling` by
team_turn), Codex limit errors, Ollama load errors ⇒ run state `paused` with
`TablePause{seat, stage, code, message, retryAfterSeconds, canDropSeat}`. A 429 with
retry-after ≤ 60 s waits once inside the run and repeats the call (recorded as a wait).
Resume takes a new `TablePlan` plus a `TableResumeChoice`: `.wait` (retry the same seat),
`.dropSeat` (only if ≥ 2 drafts remain), `.swap(TableSeat)` (marks the run
`partiallySubstituted` when a draft or the editor is swapped). Every wait/drop/swap goes in
the receipt.

## 6. Local (Ollama) table seats

`LocalTableTurn`: `/api/chat` like `LocalAIAdapter`, with the same cloud-disabled checks and
installed-weights verification, but `num_ctx` chosen per model after a free-memory check
(`host_statistics64`: free + inactive pages): 16,384 if ≥ 12 GB free beyond the model's
weight size, 8,192 if ≥ 6 GB, else refuse with "not enough free memory". `num_predict` 3,000
for drafts/edit, 800 otherwise; system prompt without the 90-word rule; prompt cap 48 KB.
Tokens per second from `eval_count / eval_duration`. Classic local calls are unchanged.

## 7. Tiers (presets with real ids)

Codex slugs from the cache: `gpt-6.2-sol`, `gpt-6.2-astra`, `gpt-6-luna`. Claude:
`claude-fable-5-2`, `claude-opus-5-5`, `claude-sonnet-5-5`. OpenRouter ids verified against
`/api/v1/models` at build time (Gemini 4 Carbon/Hydrogen, Kimi K3.1 Pro, Qwen4 Max,
DeepSeek V4.1 Flash 1017 snapshot, Muse Ember). Ollama: `qwen3.5:35b`, `gemma4:26b`.
Presets follow the PLAN_V3 Tiers table; Auto picks per the PLAN_V3 Auto rules.

## 8. Verified ids (public `GET /api/v1/models`, 22 Nov, 476 models)

`google/gemini-4-carbon` ($2/$10 per Mtok listed), `google/gemini-4-hydrogen` ($1.5/$7.5),
`moonshotai/kimi-k3.1-pro` ($0.24/$8.40 listed; PLAN_V3 says only Moonshot serves it
no-retention at $2/$10 — the registry keeps the PLAN price as the estimate until
`usage.cost` shows otherwise), `qwen/qwen4-max` ($1.425/$4.275), `deepseek/deepseek-v4.1-flash-1017`
($0.15/$0.60), `meta/muse-ember` ($0.10/$0.50). Response fields: `id`, `pricing.prompt` /
`pricing.completion` (USD per token, strings), `context_length`, `supported_parameters`.
Batch pricing is offered as `:batch` model-id suffixes (about half price); the OpenRouter id
rule therefore allows one optional `:batch` suffix and rejects `:free` and `~` alias ids.
