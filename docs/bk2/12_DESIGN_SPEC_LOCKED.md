# BeanieKit 2.0 design spec: "Workbench" (locked 2026-11-23 20:20)

Owner decision: A+ Workbench revision 5 is the design. Animations may be CRT-themed but must not steal attention. This file is the source of truth for the build. Reference renders: `review-aplus/v5-Work.png`, `v5-Roundtable.png`, `v5-Dashboard.png`, `v5-States.png` and the matching `.html` files (open them for exact CSS values).

Priority order when rules collide: 1 usability, 2 accessibility, 3 consistency, 4 retro character.

## 1. Colour tokens
| Token | Hex | Use |
|---|---|---|
| ground | #171A26 | main pane background |
| rail | #131521 | title bar, nav rail, inspector, status line |
| surface | #1E2232 | secondary keys, fields |
| raised | #272C3F | selected row, hover, user message |
| line | #343A50 | hairlines, unlit stage bar |
| control | #6E7898 | control borders (3.96:1 on ground) |
| deep | #0B0C12 | key shadow edge, inset top/left edge |
| ink | #F5EAD4 | primary text, primary key fill |
| ink2 | #C3BCAA | secondary text |
| mute | #A9A493 | tertiary text, timestamps |
| terminal | #0F1118 | terminal, table screen, segment displays |
| phosphor | #8FE6A0 | terminal text only |

State colours (one meaning each, never decoration):
| Token | Hex | Means | LED shape |
|---|---|---|---|
| gold | #E2B44C | needs you, and the request is still valid | exclamation mark |
| teal | #65C9BC | an agent is running right now | filled 8 px square |
| coral | #F08770 | Roundtable | diamond |
| red | #FF6369 | stopped or failed | cross |
| done grey | #9AA0B8 | finished | tick |
| queued grey | #9AA0B8 | waiting its turn | three dots |
| off grey | #9AA0B8 | not connected, expired | hollow ring |
| ok | #C3BCAA | provider reachable, nothing running | filled 6 px square |

Diff: removed row #3B2226 with text #F3B9AE; added row #18301F with text #C9F2D2. Links are ink with an underline, never teal.
The existing nav icons and logo keep their own colours (owner decision). They are artwork, not state.

## 2. Type
| Role | Font | Size |
|---|---|---|
| Body | Atkinson Hyperlegible Next | 14, chat 15, question 17 |
| Small | Atkinson Hyperlegible Next | 12–13 |
| Labels, code, status line, timestamps | Atkinson Hyperlegible Mono | 12–13, section labels 12 with 1.5 px tracking, caps |
| Pixel headings | Beanie Pixel (existing embedded font, extended glyph set) | 20 or 30 only |
| Shortcut caps | SF Mono 12 (so ⌘ ↵ render at full height) | 12 |
Rules: pixel font never below 20 px and never for sentences. Minimum text size 12. Both Atkinson families are bundled in the app (SIL OFL), not system-installed. The embedded pixel font is checksum-pinned by a test and stays untouched; the extended glyphs `· ? > < % # = … › €` ship as a second font file, "Beanie Pixel Ext".

## 3. Shape and depth
- Square corners everywhere. Only the macOS traffic lights are round.
- Notched 4 px corners are reserved for decision surfaces: approval, disputed claim, expired request, the "needs you" card.
- Keys: 1 px border, 3 px bottom edge, fill surface (secondary), ink (primary, one per view), red outline (Stop). Pressed: moves down 2 px, bottom edge 1 px.
- Inset fields (composer, command, log, segment display): top and left edge deep, bottom and right edge line.
- No blur, no glow, no gradients, no drop shadows. The one hard shadow is under the Roundtable table.
- Dot grid (16 px, #2A3044) on main panes only.

## 4. Layout
- Title bar 52 px: project picker, breadcrumb, pinstripe filler (drag area), pickers, Stop. It never wraps.
- Nav rail 176 px: Dashboard, Work, Roundtable, Studio, Guardian, then Harri (the former Butler) and Settings at the bottom.
- Work: thread list 216, chat flexible (min 380), inspector 372.
- Roundtable: main flexible, result panel 300.
- Status line: one row of provider LEDs, never wraps.
- Narrow windows: below 1180 the inspector/result panel hides and a toolbar key shows it as an overlay; below 1000 the thread list collapses to LED plus two-letter code and the pickers move into an overflow menu. Minimum window stays at today's 980 × 700, so the icon-only rail from the mockups is not built now.

## 5. Components (every one needs default, hover, pressed, focus, disabled)
Key (primary, secondary, stop, small), picker key, LED, stage bar (done, working, needs-you, todo, stopped), thread row, message (you, agent), collapsible tool note, approval card, command block, composer, inspector tabs, diff row, terminal (plain and phosphor), segmented switch, queue row, "needs you" card, segment-display counter, hour chart, provider row, log panel, seat tile, table with screen, claim stack, status line, empty state, error state.
Focus: 2 px ink outline, 2 px offset, on every control. Keyboard in this build: the app's existing shortcuts stay (⌘1/2/3, ⌘K screen finder, existing ⌘N). The mockup shortcuts ⌘↵ allow and "Always allow" belong to the later live-agent Work and are not built now.

## 6. Motion: CRT-themed, calm
Setting **Screen effects**: Off, Calm (default), Full. Reduce Motion forces Off. Increase Contrast turns off scanlines and the dot grid.
All motion uses stepped timing (3 to 8 steps), not smooth easing. That is what makes it read as a CRT and not as a web app.

| Effect | When | Length | Calm | Full |
|---|---|---|---|---|
| Key press | on click | 60 ms | yes | yes |
| Stage bar march | only while an agent is working | loops | yes | yes |
| Needs-you LED blink | when a request arrives | about 30 s, then steady | yes | yes |
| Phosphor decay on a changed row | when a thread changes | fades once, about 10 min in the app (8 s in the mockup) | yes | yes |
| Status line power-on | cold launch and wake only | under 1 s | yes | yes |
| Stop "switch-off" | on Stop | bar collapses to a line, 200 ms | yes | yes |
| Packet hop on the table | one hop per debate message | 200 ms each | yes | yes |
| Scanlines in terminal and table screen | static | none | yes | yes |
| Harri bob | once on news, and on hover | 0.5 s | no | yes |
| Launch warm-up flicker | cold launch | 0.5 s | no | yes |
| Full-window scanlines | static | none | no | yes |

Budget: at most one looping animation on screen, and only for real work in progress. Nothing loops while the app waits for the owner. Nothing animates on navigation. No sound in this build.

## 7. States that must exist
Shown in `v5-States.png`: approval expired, provider down, Roundtable seat failed, empty Work, run stopped, offline. Also required: loading (LED queued plus one line of text, no spinner), first launch with no project, permission denied, long text truncation with a tooltip.
Every state says what happened, what was kept, and what the owner can do next.

## 8. Copy rules
Plain words, sentence case, no exclamation marks, no greeting. Headlines state facts ("1 needs you"). Buttons are verbs. Numbers carry units and a source time ("31% used, checked 18:20"). Never show a figure the app cannot measure; say "no live gauge".

## 9. SwiftUI mapping
- `design/tokens.json` is the single source; a script generates `BKTheme.swift` (colours, sizes, spacing 2/4/6/8/10/12/14/16/20/26). Old screens keep `WorkshopTheme` until their own stage.
- Components are flat files `macOS/BeanieKit/BK*.swift` (fixture scripts copy the folder flat): `BKKey`, `BKLED`, `BKStageBar`, `BKNotchedPanel`, `BKInset`, `BKSegmentCounter`, `BKStatusLine`. LEDs and segment digits are drawn with `Canvas` on whole-pixel coordinates, `.interpolation(.none)` for bitmaps.
- Stepped motion: a frame index from `TimelineView(.periodic)`, paused when idle or hidden. The 10 minute decay is a colour computed from a timestamp and refreshed once a minute. No `.spring`, no implicit `.animation` on layout.
- Narrow layout: one `GeometryReader` at the root publishes a size class through the environment. `NavigationSplitView` is replaced by an `HStack`.
- Every component gets an accessibility label that names the state in words, and the LED shape is never the only carrier.

## 10. Known gaps (not blockers)
- Dashboard still shares the logo drawing; it needs its own icon later.
- Butler is now Harri, a techno-wizard butler. The build uses the cleaned sketch `harri_v1_40x44.png` as a placeholder in new views; final art and poses are a separate task.
- The mockups show a live-agent Work (chat, terminal, commands). This build makes Work a task page over the existing reviewed flow; `16_TRUTH_MAP.md` says which mockup elements are real. The mockups stay the target for the later engine.
- The mockups were rendered on Linux; ⌘ and ↵ sizing must be checked on the Mac.
- Revision 5 has not had a third independent review. The build's own screenshot review is the next check.
