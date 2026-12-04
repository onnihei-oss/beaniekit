# Roundtable benchmark tasks (DRAFTS)

All 24 tasks (`T01.json` to `T24.json`) are drafts for the owner to edit or replace. See `docs/roundtable/PLAN_V3.md`, "Benchmark and kill criteria". Review artefacts and business numbers are invented; check them before use.

Fields:
- `id`, `area`, `mode` (plan, review, brainstorm, research, decide), `title`, `brief` (the text as a user would type it).
- `constraints`: `text` plus an automatic `check` (`maxWords`, `mustMention`, `mustNotMention`).
- `plantedFlaws` (review tasks): 3 per task, each with an `id`, a description and `detect` entries for the checker: phrases, or all-of groups `{"all": [...]}`, that state the correction or the specific defect diagnosis. A phrase that occurs in the task brief, or that equals or contains a `mustMention` value, is rejected at load.
- `checkable` (research tasks): claims with a public URL where each can be verified.
- `grounding`: repo docs used, or "thin — owner please replace".
- `draft`, `pilot` (6 tasks), `runTwice` (8 tasks, to measure run-to-run variation).

Pilot tasks:
- T02 game-design, review: Review an autosave design note (a stand-in in the public copy)
- T06 architecture, review: Review a session storage design
- T09 audio-dsp, plan: Publish Mode breath detection test plan
- T13 research, research: Godot facts for a macOS game prototype
- T19 visual-ux, brainstorm: Roundtable session screen: making disagreement legible
- T21 business, plan: Launch plan for Publish Mode
