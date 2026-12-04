# The Workshop — maintaining and improving BeanieKit

## Purpose
A dedicated tab treats BeanieKit as a permanent project using shared tasks, agents, evidence and reviews. It must remain useful without an LLM: health facts, error details, recovery controls and change history are ordinary application features.

Internal areas:
1. **Health & Diagnostics:** crashes, failed jobs, queue pressure, memory/resource observations, storage/model/integration health.
2. **Issues & Repair:** capture a reproducible problem, inspect evidence, prepare a bounded candidate fix.
3. **Improvements:** user ideas, usability, technical debt and performance work.
4. **Testing Lab:** unit/integration/contract/UI/visual/permission and recovery evidence.
5. **Updates & Recovery:** known versions, change manifests, approved install path, migrations and last-known-good recovery.

Toolbox continues to own integration installs/configuration and capability tests. Workshop displays related faults and links back to Toolbox rather than creating competing settings.

## Reporting a problem through the Butler
“Something is broken” or “this page is slow” can create a scoped issue draft containing app build/revision, current route, reproducible steps, expected/observed behavior, relevant job IDs and an optional owner-approved screenshot. Collect only necessary logs; redact credentials and unrelated project/personal content. Large attachments and cloud diagnostic sharing need explicit scope approval.

Deduplicate repeated failures and preserve occurrences. Distinguish observed evidence from the model's suspected cause. Do not fabricate a stack trace, execution measurement or successful reproduction. A screenshot of an empty pane is not a diagnosis by itself.

## Safe repair pipeline
`issue → reproduce in controlled environment → bounded repair plan → isolated candidate → checks → human review → separately approved installation → post-update smoke check → retain recovery path`

Before modifying source, record actual repo path, branch/HEAD, dirty/index/untracked state, existing instruction files and current milestone. Preserve the owner's work without reset/clean/force/stash tricks. A branch or Git bundle alone does not preserve untracked files and working-tree edits. Use the project's existing approved snapshot policy and test it.

Use an isolated candidate branch/worktree or a controlled copy appropriate to the existing workflow. Linked Git worktrees share repository resources [S05]; they are neither a security sandbox nor an off-machine backup. Restrict worker commands, output roots, environment, secrets and network separately. Inspect build/test scripts for side effects before running them. Test against fixture data, not the owner's live Downloads, DAW sessions, archive or production app store.

Changes to authorization, storage protection, update logic, migrations and test harnesses are especially sensitive. Show them explicitly for review. A repair must not disable a failing test, weaken a permission boundary or alter its own evaluation criteria merely to become green. The Challenger can review the reasoning, but deterministic tests and owner review still apply.

## Testing Lab
Record exact candidate revision, app/build identity, host OS/tool versions, commands, exit codes, output/artifact paths and test results. Separate automated, visual and owner checks. Generated screenshots and mock output are not test evidence.

Required classes when affected: regression; state transitions/deduplication; permissions and prompt injection; filesystem boundary; interrupted operations; local model fallback; app help/route consistency; view resizing/keyboard/reduced motion; data migration and recovery; external integration smoke tests explicitly authorized for the candidate.

Use a sandboxed/disposable application-data profile for candidate runs. Reusing the production database or launch identity can invalidate isolation even if the binary lives in another folder. The exact bundle ID, entitlements, keychain and data-profile strategy must be derived from the actual build configuration and tested, not invented here.

## Installation and rollback
Do not overwrite the running app. Reuse an existing trusted update/install approach when present; otherwise stage a candidate and make installation a separate explicit action. Keep release/signing/notarization requirements and distribution decisions intact. No disabling platform security, changing signing identities, or credential access by the model.

A rollback requires compatible **binary plus app state/configuration**, not just an older executable. Before schema-affecting updates, create and verify a consistent application-state backup with the actual storage engine's supported method. For SQLite, the documented backup facilities are relevant [S06]; if the app uses another store, use its supported migration/snapshot mechanism.

Test upgrade on a copy, interruption, first launch, failed startup, and restoration. Record schema compatibility. Never open a newer store with an older app unless explicitly supported. Preserve post-update user changes before rollback; do not silently discard them by restoring an old snapshot. When reconciliation is needed, explain it and preserve both versions.

Recovery controls should include safe launch mode with optional integrations/automation off, viewing last errors, restoring an approved compatible snapshot, and exporting a redacted diagnostic bundle. The model being unavailable must not block recovery. A recovery mode cannot bypass filesystem or owner approvals.

## Proactive improvements
Prepare suggestions from actual observations: repeated failures, expensive scans, stale help, oversized app logs, unused queued work or measured regressions. Update availability may be checked only through approved endpoints; it does not prove that an update fixes a bug. Version changes need notes and relevant tests.

Bound discovery and retries. Show why an improvement is suggested and its likely cost/uncertainty. No autonomous endless self-improvement loop, hidden benchmark telemetry, or automatic policy expansion.

## Incremental first version
Ship real health states and bug capture before an automatic code-repair UI. Then expose the existing engineering workflow inside Workshop. Candidate creation, tests and evidence are useful even before an installer exists. Label unavailable repair/update operations honestly rather than adding decorative working-looking buttons.
