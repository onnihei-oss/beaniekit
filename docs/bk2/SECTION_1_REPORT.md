# Section 1 report: preparation

Branch `bk2/workbench` (from `roundtable-v2` 02de870). 2026-11-23 21:30 to 2026-11-24 01:15, about 3 h 45 min. Nothing pushed or merged. No app source code changed in this section.

## What was done
| Stage | Result | Commits |
|---|---|---|
| K kickoff (owner present) | K1 signing identity skipped; K2 every offline test script run once; K3 SwiftUI Pro skill installed (pinned, no hooks), the other four design tools declined; K4 Codex app-server trial reached the protocol but stopped on the Codex weekly limit; K5 Anthropic key stored, Max API credit confirmed; 335 old test temp folders deleted with the owner's yes (64 GiB free) | bc31489, 16b3696, 632a2aa, fc8823d, 6bb8d6f |
| S0 backup and baseline | copy-only backup of `local-data/` and Application Support/BeanieKit to `~/BeanieKit-backups/2026-11-24/`, 424 files, checksums match; baseline recorded; 11 fixture screenshots | c387886 |
| S1 truth map and decisions | every truth-map row verified against the code with file:line evidence, 17 rows corrected or added; one decisions entry | 2234b01 |

## Tests
| Suite | Result |
|---|---|
| Swift (`bash scripts/build-mac.sh test`) | 683 tests, 1 skipped, 0 failures (K2 and again at the S0/S1 gate) |
| Python (`python3 -B -m unittest discover -s tests`) | 352 tests, 1 known error (K2 and gate) |
| Native UI (`bash scripts/test-native-ui.sh`) | 19 tests, 18 pass, 1 skipped (K2); the six screenshot tests passed again in S0 |
| Extra UI and guard scripts | 6 pass; 7 fail or cannot stage on unchanged source and are recorded as "failed before the build" (`BASELINE.md`) |
| New-shell UI tests | none yet (S3 adds them) |

## Screenshots
`qa/bk2/baseline/` (11 images of the classic shell from the fixture workspace). No design review: section 1 has no new UI.

## Deferred (`DEFERRED.md`)
Signing identity (K1); rerun the K4 trial after 2026-11-24 17:05; whether to repair the 7 pre-existing failing UI scripts in a separate pass.

## What the truth map changed for the next sections
The status line can show only "found / not found / key stored / limit reached until …", never a usage percentage or month spend. The Dashboard hour chart cannot place table runs in time except by their session's `updatedAt`. The Roundtable stage bar has nine engine stages to show, and claim marks have four real names. The new bar's Stop must keep today's enablement. Details: `TRUTH_MAP.md`.

## Next: section 2 (look and shell)
S2: `design/tokens.json` and the `BKTheme.swift` generator, the bundled Atkinson fonts and "Beanie Pixel Ext" registered at launch, the `BK*` components and the gallery under Settings › Developer. S3: the Workbench shell as chrome around the unchanged screens behind `BEANIEKIT_SHELL`, the screen registry, new-shell UI tests, and the classic native suite after the gate. Estimate 16 to 24 agent hours, no owner input needed. Start line: `start section 2`.
