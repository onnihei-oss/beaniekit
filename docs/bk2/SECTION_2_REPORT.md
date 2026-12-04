# Section 2 report: look and shell

Branch `bk2/workbench`. 2026-11-24 01:15 to 03:15, about 2 h of agent time (estimate was 16 to 24 h). Nothing pushed or merged.

## What was built
| Stage | Result | Commit |
|---|---|---|
| S2 tokens, fonts, components | `design/tokens.json` and a generator for `BKTheme.swift`; Atkinson Hyperlegible Next and Mono and Beanie Pixel Ext bundled and registered per process; keys, LEDs, panels, stage bar, segment counter, status line and state panels as `BK*.swift`; a component gallery under Settings › Developer; pure rules (signals, shell choice, size classes, stepped motion, contrast) in `BeanieKitCore/WorkbenchDesign.swift` | 92e6460 |
| S3 shell | the Workbench window: 52 pt title bar under centred traffic lights (project picker, breadcrumb, pinstripe drag area, Find screen ⌘K, the existing Stop keys), 176 pt rail (Dashboard, Work, Roundtable, Studio, Guardian, Settings), status line, Studio empty state. The existing screens are hosted unchanged through one screen registry. **It is now the default.** | e09fd90 |

## How to switch shells
- Settings › Developer › Window shell: Workbench, Classic, or Build default (Workbench). Applies after quitting and reopening.
- Launch variable `BEANIEKIT_SHELL=classic` or `workbench` overrides that.
- Any launch that pins `BEANIEKIT_ROOT` (every test script) stays classic unless `BEANIEKIT_SHELL` says otherwise, so the existing suites run unchanged.

## Tests (final tree)
| Suite | Result |
|---|---|
| Swift | 691 tests, 1 skipped, 0 failures (8 new) |
| Python | 358 tests, 1 known error (6 new pass) |
| Workbench UI (`scripts/test-workbench-ui.sh`, new) | 8 of 8 pass, including Stop and Quit compared in both shells |
| Classic native UI | 19 tests, 18 pass, 1 skipped by design, same as the baseline |

## Screenshots
`qa/bk2/s2/` (gallery, 3 images) and `qa/bk2/s3/` (shell, 11 images). Each stage had a fresh-subagent review in two rounds; what remains is in `DEFERRED.md`.

## Deferred (new in this section)
Rows 5 to 11 in `DEFERRED.md`. The two worth a look: the minimum window is 980 × 752 in the Workbench and 980 × 740 in the classic shell, not the spec's 700 (the old Roundtable screen needs the height; S4 moving the Butler dock should help), and the project picker still opens the native rounded menu.

## Next: sections 3 and 4
Section 3 (S4): the Butler dock moves out of `GuardianLabView.swift` as a pure move, then the read-only `ActivityFeed`, the Harri rail card and tab, and the Dashboard. Section 4 (S5): Roundtable with Classic and Table in one screen. They do not depend on each other; `start sections 3 and 4 together` runs them as two lanes in separate worktrees. Start lines: `start section 3`, `start section 4`, or `start sections 3 and 4 together`.
