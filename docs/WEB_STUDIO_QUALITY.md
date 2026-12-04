# Web Studio — design and release quality contract

## User goal

Build *distinctive, professional, modern but personal* sites for Publish Mode, The Bearded Beanie's creator work and game showcases. Never treat functional HTML or a nice prompt-generated screenshot as proof of a good website.

## Specialist process

1. **Discovery and real content:** target audience, hierarchy, brand constraints, calls to action, accurate feature claims, real screenshots/assets and existing website audit.
2. **Divergent design:** at least 2–3 intentionally different art directions from creative agents, using clear typography, spacing, palette, visual references and distinctive composition. No default generic gradients/card grids unless justified.
3. **Approval:** user chooses or combines directions before development. Preserve reference screenshots and decisions.
4. **Implementation:** choose simplest maintainable stack for the site, retain accessible semantics, semantic HTML, image alt text, keyboard navigation and reduced motion preferences.
5. **Browser QA:** Playwright screenshot/e2e tests for mobile (e.g. 390), tablet (768) and desktop (1440); check overflow, text breaks, layout shifts and interactions. Visual agent critiques actual renders.
6. **Independent quality:** Axe automated accessibility checks plus manual keyboard review; Lighthouse performance/SEO budgets, image size, metadata, robots/canonical as appropriate, forms/links and error states.
7. **Preview and approval:** stage on selected hosting with proper secrets handling. Deploy only with explicit authorization; rollback documented.

## Integration shortlist (conditional, never auto-installed)

- Claude Code `frontend-design` skill/plugin, the available Codex web-build plugin/skill and Vercel web-design guidelines, after source verification.
- Playwright MCP + `@playwright/test` for actual browser verification.
- Chrome DevTools MCP for deeper performance/network debugging; avoid duplicate browser control when not needed.
- Lighthouse CI and axe-core Playwright, after ensuring project Node setup is correct.
- Context7 for framework docs (plugin *or* standalone MCP, not both unless justified).
- Publish Mode website may remain static HTML/CSS/JS if sufficient; do not auto-migrate to Next.js.

## Acceptance for website quality

- Content claims trace to real product information and owner approval.
- User can inspect at least two distinct designs with concrete screenshots, not just text concepts.
- All required visible sections designed intentionally and coherent; typography, spacing, contrast and responsive layouts reviewed.
- No runtime errors or broken essential links; contact/download CTAs work in preview.
- Tested with keyboard and at least three screen widths; overflow, focus, reduced-motion and semantic landmarks checked.
- Automated a11y/performance outputs are attached, but not misrepresented as full WCAG compliance.
- SEO metadata, robots/canonical as relevant, media compression and actual render screenshots reviewed.
- Deployment and DNS changes require separate owner approval.

## BeanieKit's own UI can use the same process

Run Web Studio art-direction exercises on BeanieKit for layout quality, but do not build the Mac app as a website. Native SwiftUI is the primary product.
