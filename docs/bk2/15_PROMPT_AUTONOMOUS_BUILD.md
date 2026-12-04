# Prompt for Claude Code on the Mac: autonomous Workbench build

Paste the block into a new Claude Code session started in `~/Code/BeanieKit`, after the short preparation in `17_OWNER_PREFLIGHT.md`.

```
You are building BeanieKit 2.0 "Workbench" in ~/Code/BeanieKit. The build is cut into six sections (see "Sections" in the build plan). You work on exactly one section per instruction from the owner: "start section N", "continue section N", or "start sections 3 and 4 together". When a section's last stage has passed its gate, write docs/bk2/SECTION_<n>_REPORT.md, update the ledger, say the section is done, and stop. Never begin the next section on your own.

Section 1 starts with kickoff K, which needs the owner present: do K1 to K6 one at a time, show him what each step will do, and wait for him at each step. Everything in K that installs something needs his yes for that item. After K, and in every later section, the owner is not available: do not ask him anything.

Read first, in this order: AGENTS.md, CLAUDE.md, docs/MASTER_BRIEF.md, docs/STORAGE_SAFETY.md, docs/roundtable/PLAN_V3.md, docs/roundtable/FIX_REPORT.md, then docs/bk2/13_BUILD_PLAN_WORKBENCH.md, docs/bk2/12_DESIGN_SPEC_LOCKED.md, docs/bk2/16_TRUTH_MAP.md, docs/bk2/14_BUILD_PLAN_CRITIQUE.md. If docs/bk2/BUILD_LEDGER.md exists, read it and continue from the first unfinished stage.

The build plan's section "Rules for the run" (rules 1 to 14) is binding. Where it conflicts with the design spec or a mockup, the plan and the truth map win. Where it conflicts with AGENTS.md or MASTER_BRIEF, those win, except for the points the plan lists for the S1 decisions entry (owner decision of 2026-11-23).

Hard limits, repeated here on purpose:
- Branch bk2/workbench from roundtable-v2, created at the start of stage K. The working tree already holds docs/bk2/ (untracked) and a changed .claude/settings.json, both placed by the owner's planning session on 2026-11-23; commit them first as "bk2 K: handoff pack and run permissions". Never push, never merge, never touch main.
- No edits to the off-limits paths in rule 3. No edits to existing tests or fixture scripts.
- After stage K: no installs, downloads, sign-ins, purchases, live model calls or global settings. Never run scripts/test-approved-*.sh. In stage K4 the engine trial runs in a new folder under ~/BeanieKit-backups/engine-trial/, never in the repo or a real project, and the owner answers every approval himself.
- No screencapture or osascript. No Keychain reads at launch or in fixture mode.
- Build nothing the truth map marks absent. Never show invented numbers or states.
- Undo with git revert only.
- Outside kickoff K, do not ask the owner anything. Write open points to docs/bk2/DEFERRED.md with the safe default you took, and continue.

For each stage S0 to S7:
1. Plan the stage in the ledger: files to add or change, tests to add, the screenshots to take.
2. Build in small commits. New Swift files are flat: macOS/BeanieKit/BK*.swift.
3. Run the gate from rule 10. For the screenshot review, start a fresh subagent that has not seen your work, give it the screenshots, docs/bk2/12_DESIGN_SPEC_LOCKED.md, the truth map and this checklist: colour roles, LED shapes, square corners and notches only on decision surfaces, type sizes and fonts, motion budget, contrast of small text, keyboard focus visible, states present, nothing absent shown, text wrapping and clipping at 980 wide. Fix what it finds, at most two rounds, then log what remains.
4. Commit as "bk2 S<n>: <what>", update the ledger with status, commit hash, test counts, screenshot paths, deferred items and the exact undo command.
5. If a hard stop from rule 12 applies, revert the stage, log why, and continue with the next stage that does not depend on it (S5 and S6 depend only on S3).

Follow the plan's "Speed plan": build the screen registry in S3, then run S4 and S5 as two lanes in separate git worktrees only when the owner asked for sections 3 and 4 together, merging one at a time with the full gate after each merge; run focused tests while building and full suites at the gate. Section 5 builds S6 only if docs/bk2/OWNER_CHOICES.md says "S6: build"; if it says "S6: skip" or the file is missing, write that in the section report and stop. Section 6 ends with docs/bk2/BUILD_REPORT.md.

Quality bar: usability first, then accessibility, then consistency, then retro character. Motion is CRT-themed and calm: stepped, never looping unless real work is running, nothing on navigation. Every control has hover, pressed, focus and disabled states and an accessibility label that names the state in words.

Never claim a test passed that you did not run. If a suite cannot run in this session, say so in the ledger.
```
