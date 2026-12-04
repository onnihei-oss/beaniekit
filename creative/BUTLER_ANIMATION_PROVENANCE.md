# Butler complete-pose artwork — 2026-10-25

New sibling candidate assets made in this work chat with the built-in `image_gen.imagegen` tool, transparent backgrounds and the existing Butler artwork as identity reference. The original portrait is unchanged. No API-key script, external image endpoint, font installation or native-app generation adapter was used. These are candidate sprites awaiting owner acceptance, not proof of production animation quality.

## Assets and actual constraints

- `ButlerThinking-v2.png` — SHA-256 `95e50a08c041fc2498bca44d33657c0aa8ab9141aa9043c10059136e99bd6d11`, 1,974,658 bytes. Original generated filename `exec-a955d1e5-f8fc-45a0-94a1-4615e915e179.png`.
- `ButlerWave-v2.png` — SHA-256 `6f9af5519a532211d5a73b3f4484f82c0f1814ee1021f77cfa989816447f14c7`, 2,037,921 bytes. Original generated filename `exec-76fa03a3-afa8-4c52-9ee5-40f29d751d23.png`.
- `ButlerGreeting-v3.png` — SHA-256 `3befe6bd4cc50db32cf2602e94d420bfe8c6a530bb8ad13e5c28357431b825dc`, 1,555,848 bytes. Original generated filename `exec-283f41d2-cc7a-48ed-8d6f-d2ebc8b61edc.png`.

Thinking: 1448×1086 alpha PNG, twelve inspected 362px cells in a 4×3 grid. Rest → lift → beard contact/scratch → return. Wave entry/exit: 1448×1086; only the four inspected top-row cells are valid. Its generated lower rows have five and three figures and are deliberately excluded. Greeting hold: 1254×1254 alpha PNG, four inspected 627px cells in a 2×2 grid with palms tilting beside the cheek. Runtime Swift crops exact cells, registers whole poses by measured eye centres and cycles the hold. It does not cut up or rotate the head/arm. Minor generated torso/shape variation remains a visual acceptance concern; registration is not proof of fluid animation.

The original generated PNGs remain under the chat’s generated-images directory. Copies above are repository resources. Read-only AppKit measurements inspect dimensions/alpha/cyan-eye components; no Python raster editing or resampling was used. Asset cropping/registration is native rendering. Original `ButlerPortrait-v1.png` remains hash `df5a7d461428d60a99d058b9187f8f64a8384076d8173cb17a0615e61caf5d3b` for kits and the legacy standalone worker contract.

## Generation briefs

The first two briefs requested exact 4×3 equal-cell complete-bust thinking and greeting sheets, preserving the robot’s beanie, square glasses, teal eyes, mechanical brass beard, cream/gold arm and navy waistcoat/tie. The thinking brief specified a rest/lift/beard-contact/scratch/lower/rest sequence. The greeting brief specified a shoulder-connected lift/side-to-side/lower sequence. The second output failed the requested grid below its top row; this failure is retained rather than described as a valid twelve-cell sheet.

Exact final greeting-hold prompt:

```text
Production sprite-sheet EDIT for the existing BeanieKit robot Butler. Preserve the reference character identity precisely: navy knitted beanie, square charcoal glasses with happy teal eyes, cream metal face, golden mechanical beard, navy waistcoat/teal tie, cream and gold robot arms. Create ONE square transparent sheet divided into EXACTLY TWO columns and TWO rows of equal square cells. FOUR complete front-facing head-and-shoulders busts, ONE centered bust per cell, absolutely no extra figures. Every bust has the same scale, exact same stationary head, chest and opposite shoulder, flat bottom baseline, and generous transparent margins. ONLY the character's right forearm/hand, on the viewer LEFT, changes. It must visibly connect at the shoulder and elbow with the matching original cream/brass sleeve, wrist and five-finger robot hand. All FOUR poses hold the palm beside the left cheek at eye height for a friendly tiny wrist wave: cell top-left palm tilted 12 degrees outward; top-right palm upright; bottom-left palm tilted 12 degrees inward; bottom-right palm upright. Fingers remain together and readable; natural joint proportions, no gloves, no detached limb, no floating hand, no extra fingers. These four poses will loop as a subtle greeting, with entry/exit supplied by another asset. Crisp refined pixel art and deliberate stepped silhouettes, no blur, no text, no UI, no ground shadow, no frame borders or grid lines. Transparent background. The reference is identity only, do NOT reproduce its 4x3 grid: this output MUST be a square 2x2 sheet containing exactly four uniformly registered portraits.
```

Reference for this final edit: `ButlerThinking-v2.png`; tool `transparent_background: true`. Prompt requirements are art direction, not claims that every requested property was achieved. Exact rigid pose/eye alignment was measured and corrected in the renderer; actual playback must be inspected at dock and larger native sizes, with Motion off and Reduce Motion.
