---
name: web-visual-review
description: Critically inspect a running site in real browsers and evaluate visual polish, responsive layout, interaction states and fidelity to an approved visual design. Use after any meaningful website UI change.
---

# BeanieKit · Visual Website Review

Source code is not evidence that a design works. Use a real browser for visual decisions.

## Procedure

1. Run the project's dev/preview server using the project-documented command; never assume a port or public URL.
2. Use Playwright for stable click/typing/navigation and screenshots. Use Chrome DevTools for rendering, network and performance diagnostics when needed.
3. Capture actual rendered screenshots at 375×812 (small phone), 768×1024 (tablet), 1440×900 (desktop), plus any project-relevant size.
4. Examine the hero first, then full-page spacing rhythm, nav, sections, typography, images/video, mobile navigation, forms, download links, hover/focus/disabled/error states.
5. Identify overflow, clipping, text wrapping, low contrast, invisible focus, page jumps, excessive animations, generic repeated sections and missing real assets.
6. Compare screenshots with the approved direction. Record discrepancy, likely cause, priority and specific fix.
7. Implement changes in a controlled loop, repeat screenshots, and stop when acceptance criteria hold or a user decision is needed.

## Output

Show filenames of genuine screenshots, viewport sizes, pass/fail evidence and remaining issues. Never claim browser or screenshot testing happened when the browser integration was unavailable. Screenshots augment, not replace, keyboard and accessibility testing.
