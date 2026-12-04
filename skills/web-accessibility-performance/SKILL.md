---
name: web-accessibility-performance
description: Audit and improve website accessibility, responsive usability, Core Web Vitals, browser errors, SEO basics and page weight using measured evidence instead of model guesses.
---

# BeanieKit · Accessibility, Quality and Performance

## Verification pipeline

1. Perform human-semantic review (labels, headings, navigation, focus order, skip links as appropriate, keyboard-only use).
2. Run `@axe-core/playwright` on representative pages and interaction states if installed. Automated accessibility checks are partial, not WCAG certification.
3. Run Playwright tests for primary user journeys and capture screenshots at narrow and wide viewports.
4. Check browser console, failed requests and 404s. Inspect keyboard, reduced-motion and dark/light modes where supported.
5. Measure with Lighthouse/Chrome DevTools (prefer repeated lab runs plus field data if available); inspect LCP, CLS and INP where meaningful.
6. Inspect title, descriptions, canonical URLs, sitemap and robots as appropriate, sharing metadata, and content semantics. Avoid SEO promises and keyword stuffing.
7. Produce a prioritized report linking each claim to a real tool result, file, screenshot, or explicit manual observation.

## Reporting

Use `PASS`, `FAIL` or `NOT TESTED` per category. Separate lab measurements from field metrics. Report actual measured values with context; do not invent targets achieved.
