---
name: web-implementation
description: Implement approved professional website designs with maintainable code, real content, responsive layouts, good semantics and testable behavior. Use when coding or refactoring a website for the Bearded Beanie projects.
---

# BeanieKit · Website Engineering

Operate inside a user-approved repository and preserve its established stack unless an explicit migration is approved.

## Working method

1. Read `AGENTS.md`, project brief, design tokens, existing components, dependencies and test commands.
2. Inventory existing code, assets and paths before editing. Work in a dedicated branch or worktree; keep edits scoped.
3. Implement the approved visual specification using semantic HTML, correct heading order, links with understandable names, properly labelled controls, keyboard support, and meaningful empty/error states.
4. Build mobile layouts intentionally; do not rely on shrinking desktop components. Test narrow, tablet and desktop sizes.
5. Optimize asset dimensions, formats, fonts and loading behavior. Avoid dependencies or client-side JavaScript when not needed.
6. Keep integration secrets server-side; don't put private tokens into client bundles or screenshots.
7. Make content easy for the owner to update without repeated agent sessions. Prefer simple content files for small sites.
8. Run build, lint, tests and visual regression checks where configured. Report proof and unverified areas.

## Stack guidance

- For a simple portfolio, product landing page or documentation hub: prefer static HTML or Astro, subject to the existing repo.
- For genuinely interactive web tools: use an appropriate framework, selecting React/Next.js only when requirements justify it.
- If React/Next.js is used, refer to current Vercel React Best Practices; don't apply React rules to unrelated stacks.

## Definition of done

No deploy without site owner's approval, valid builds, inspected actual browser output, mobile behavior, keyboard navigation, accessible-name review, working links and credible content. Never silently change the approved design.
