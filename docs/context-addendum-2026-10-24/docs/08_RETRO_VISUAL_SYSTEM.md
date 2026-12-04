# Retro pixel-art design system

## Direction
A warm, slightly mechanical creative workshop: confident pixel-art identity, friendly robot companion, useful native Mac behavior. Less corporate; more personal and playful. The existing screenshot is a functional baseline to improve, not a visual target.

This is not permission to replace SwiftUI with Electron, a browser dashboard, or a giant game-rendered interface. Restyle real screens incrementally and retain working navigation, keyboard behavior and selection/editing.

## Proposed visual tokens
These colors and dimensions are initial design proposals, not owner-approved final values. Contrast-test actual combinations and obtain visual review in the native app.

| Token | Initial direction |
|---|---|
| Canvas | Deep blue-charcoal `#151C22` |
| Surface | Dark slate `#222E35` |
| Raised surface | Muted blue-slate `#2D3A42` |
| Primary text | Warm cream `#F5EAD4` |
| Secondary text | Pale grey-green `#C0CBC3` |
| Accent | Muted bright teal `#65C9BC` |
| Brass/detail | Warm blond-gold `#DAB76C` |
| Warning | Amber `#E9BB67` plus icon/text |
| Error | Soft red `#EE9C91` plus icon/text |
| Spacing | 4-point base; deliberate 8/12/16/24 gaps |
| Edges | Crisp rectangular/stepped details, short offset shadows; no pervasive pill cards |

Use semantic color names in code so high-contrast variants remain possible. Typography: pixel-display style for short headings and accents; readable system text for paragraphs/forms/chats; monospaced text for code/data. Do not ship tiny bitmap body text, fake rasterized text, or unlicensed fonts. No font files are included in this package.

Use real text, meaningful labels, screen-reader semantics, visible focus and keyboard navigation. Adopt at least 4.5:1 ordinary text contrast and 3:1 large text as design targets informed by WCAG [S07], while testing actual native usability. This is not a claim of web-standard certification for the Mac app. Honor reduced-motion preferences; nonessential animation can be disabled [S08].

## Layout
A compact, grouped sidebar with current project shortcuts; main work area; optional output/review inspector; small Butler dock and activity access. Do not let the avatar cover code, waveforms or controls. At small widths, collapse secondary areas into accessible drawers. Resize cleanly without horizontal clipping or overlapping controls.

Home should show a few meaningful resume/review cards and actual status. Roundtable should emphasize the question, project, mode, team and results. Move advanced execution details into an inspectable panel without hiding material budget/permission/failure information.

The theme must apply consistently to navigation, buttons, forms, lists, task/status chips, dialogs, empty/loading/error states and the Butler. Simply adding a robot to the current corporate-looking form does not meet the brief.

## Butler art and supplied references
`assets/butler_detailed_concept.png` and `assets/butler_pixel_concept.png` are the two generated concepts from this conversation. Identity: dark beanie, glasses, brass-blond metal beard/moustache, teal eyes, cream metal limbs and a dark butler-like vest/tie.

Inspection during package creation:
- Both images: 1024 × 1536 RGBA.
- Detailed concept: 174,121 distinct RGBA colors; alpha range 0–254.
- Pixel concept: 102,618 distinct RGBA colors; alpha range 0–254.

Despite the filename, the second image is not a finished 48×72 uniform-grid, 16-color production sprite. Both contain extensive color/alpha variation. Preserve them unchanged as design references; do not claim binary transparency, a uniform pixel grid, final licensing review or a completed animation sheet.

Production art needs deliberate cleanup/redraw on a chosen base grid, controlled palette, coherent silhouette, intended alpha treatment, integer-aligned nearest-neighbor presentation for sprite art, and tests at actual display sizes. Use a compact head/bust for a small dock and reserve a full-body figure for larger spaces. Do not expect the full 1024×1536 image to remain legible as a tiny toolbar icon.

Recommended first states: idle, thinking, work underway, review ready, blocked, done, quiet. Keep frames aligned with one silhouette/anchor and small motion; a single refined static sprite is preferable to inconsistent generated frames. Completion animation should happen once for a new relevant event, not endlessly.

## Interaction and sound
Ordinary names remain clear: Projects, Tasks, Reviews, Builds, Storage Guardian, The Workshop. Decorative metaphors must not conceal consequences. No XP, streaks, forced gamification, fake terminal spam, CRT flicker, scanlines over text or perpetual parallax.

Optional short sounds are off by default and suppressed during explicit recording/focus mode. Provide static/minimal-avatar and reduced-motion options without removing useful status. Paused, failed and review-ready must be distinguishable by text/icon as well as color.

## Native visual acceptance
Review working screens at compact and broad desktop sizes, retina and available non-retina scaling, increased text size, keyboard-only flow, reduced motion, long project names and localized/help text. Screenshots supplement hands-on use, not replace it. Include empty, busy, failed, disabled and long-result states; do not evaluate only a curated mockup.
