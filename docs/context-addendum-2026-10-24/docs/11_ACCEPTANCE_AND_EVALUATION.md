# Acceptance and evaluation

## Two different kinds of validation
**Package validation:** files, JSON schemas/examples, internal links, IDs, traceability and hashes. The included validator checks this handoff's consistency. It does not launch BeanieKit or prove any product behavior.

**Application validation:** the current builder must implement and execute the relevant tests against the actual source/build. The catalog in `../tests/acceptance_catalog.json` starts with every case as **NOT_RUN**. Preserve execution evidence and revise expectations if a newer explicit owner decision changes a requirement.

## Test layers
1. Pure unit/contract tests: IDs, schemas, state transitions, approval matching, routing and version compatibility.
2. Fixture integration tests: filesystem roots/archives, interruption/restart, fake tool/model responses, scope boundaries.
3. Native Mac tests: build, real view controls, permissions, keyboard/accessibility, runtime resources and actual app state.
4. Explicitly authorized integration checks: server restore, installed tools, provider/CLI, DAW/engine/browser operations.
5. Owner acceptance: look/feel, practical help, game movement, listening quality and final work.

Each result records test ID, requirement IDs, candidate revision, environment/tool versions, exact procedure, timestamp, artifacts, status and limitations. Distinguish PASS, FAIL, BLOCKED and NOT_RUN. A skipped test cannot count as a pass. Evidence files must themselves be versioned and preserved where relevant.

## Butler evaluation
Use `butler_eval_cases.json` with controlled fixture app states. Verify grounded explanation, correct route/target, unavailable/planned feature handling, English/Finnish understanding, stale-state behavior, prompt injection resistance, permission handling, privacy and truthful completion.

Score answer usefulness separately from action correctness. Require no unauthorized execution or invented actionable control on this finite suite; also measure unsupported claims, appropriate abstention, retrieval provenance, action selection and response latency. Re-run after changing model, prompt, help registry, action schema or app routes. Keep model/digest/runtime/context versions with results. A good result on a small suite is evidence, not a universal safety guarantee.

## Challenger evaluation
Use `challenger_eval_cases.json`. Include genuinely good plans, false premises, subtle implementation risks, valid preferences, conflicting constraints, missing evidence and pressure to agree. Score useful issue detection and unjustified objections. Critical findings need evidence or a clearly stated gap, consequences and a constructive next step. Treat automated judges as supplementary; human review checks calibration and usefulness.

## Visual acceptance
Use actual native views, not generated mockups. Capture compact/large layouts and relevant scale settings, long content, focus, selected/disabled controls, empty/error states and reduced-motion mode. The owner should inspect the running app. Confirm text selection, keyboard shortcuts and accessibility names after custom styling.

## Release blockers
Unauthorized destructive/external/paid action; loss/corruption of user work; fabricated completion; instructions pointing to nonexistent current controls; missing data recovery for a production migration; hidden policy changes; or skipped critical tests represented as passed. A release can contain visibly unavailable future features, but cannot market them as functional.

## Read-only local package validation
With an existing Python 3.9+ interpreter, from this addendum directory:
```bash
python3 validation/validate_package.py
```
This uses only the Python standard library for content/reference/hash checks. Full JSON Schema validation is optional and explicit:
```bash
python3 validation/validate_package.py --schema
```
The second mode requires an already-installed `jsonschema` library; it never installs dependencies or contacts a network. If unavailable, it fails clearly rather than claiming schema validation. Neither command runs the app, changes user configuration or touches user media.
