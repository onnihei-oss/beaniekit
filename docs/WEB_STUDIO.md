# BeanieKit Web Studio — Implementation Blueprint (2026-10-23)

## Mission

Build and maintain beautiful, authentic creator and product websites using the same model as BeanieKit's game and audio engineering: independent multidisciplinary planning, purposeful design, real implementation, independent QA and evidence-based release decisions.

First likely uses: Publish Mode product/download pages, creator portfolio with sound/game showcases, project pages for a game prototype and a private project. Do not mandate a framework, hosting vendor, design system or marketing style before inspecting each real project.

## App workflow (target, not yet implemented end-to-end)

1. **Select site:** choose a local directory (read-only inventory is implemented in v0.2); associate with a BeanieKit project and its docs/assets.
2. **Start a Web Roundtable:** team roles vary by scope. Quick = brand strategist, creative director, frontend architect. Deep adds accessibility specialist and commercial/UX critic, with separate red-team reviews.
3. **Choose direction:** compare genuinely different site concepts in a board: layout, hierarchy, typography, content, real screenshots and mobile design. Owner approves visual direction and approved product claims.
4. **Prepare implementation:** translate design into tokens and explicit pages/components/acceptance tests; assign scoped Claude/Codex coding work in a branch/worktree.
5. **Preview:** launch appropriate local development server (after owner consent), use Playwright to visit actual running pages, capture desktop/mobile/tablet screenshots; compare visually with direction and iterate.
6. **Independent audit:** different agent checks semantic UX, keyboard access, axe results, Lighthouse, network/console errors and broken journeys. Record tool outputs, not self-assessments.
7. **Publish with approval:** choose hosting (existing server/Docker or a supported cloud host); preview first, verify, owner approves production update and rollback path.
8. **Maintain:** incremental copy/asset changes, dependency security updates, screenshot regression checks and performance budgets.

## Planning team — Web Roundtable

Configured in `configs/web_team.json`. Works with current CLI coordinator by passing `--config configs/web_team.json`; defaults to preview and does not trigger paid models without explicit `--run`.

| Role | Work product |
|---|---|
| Brand and Content Strategist | Audience, brand story, approved copy, accurate product claims, CTA |
| Web Creative Director | 2–3 distinctive visual concepts, design tokens, mobile layout concept |
| Frontend Architect | Correct stack, maintainable code, accessibility groundwork, release strategy |
| Accessibility and UX Specialist | Keyboard, forms, contrast, landmarks, mobile ergonomics |
| Product and Conversion Analyst | Product value, credible calls to action, ownership/maintenance tradeoffs |
| Independent reviewer / anti-template critic | Scrutinize evidence and visual distinctiveness; challenge groupthink |

The **design reviewer must not be the only source of implementation verification**. Actual-browser captures and external audits form a separate gate. End-user approval required before promoting a design or deploying a production change.

## Recommended integrations (research links; NOT installed by this starter)

**Start with these**

1. **Claude `frontend-design` plugin**, officially maintained by Anthropic: https://github.com/anthropics/claude-plugins-official/tree/main/plugins/frontend-design
2. **Codex `build-web-apps` plugin**, official OpenAI collection: https://github.com/openai/plugins/tree/main/plugins/build-web-apps — bundles frontend-app-builder and frontend testing workflows. Scope only frontend skills; Stripe/Supabase integrations are unnecessary unless the project actually uses them.
3. **Vercel `web-design-guidelines` Agent Skill**: https://github.com/vercel-labs/agent-skills/tree/main/skills/web-design-guidelines — independent UI/a11y review guidance.
4. **Microsoft Playwright MCP or Playwright CLI+skills**: https://github.com/microsoft/playwright-mcp — choose one as primary browser interface. MCP useful for exploration and persistent sessions, CLI+skills for efficient repeatable workflows.
5. **Chrome DevTools MCP**: https://github.com/ChromeDevTools/chrome-devtools-mcp — optional during performance/console/network diagnosis.
6. **Lighthouse CI**: https://github.com/GoogleChrome/lighthouse-ci — repeatable performance and SEO/a11y score regression gates, configured per project.
7. **@axe-core/playwright**: https://github.com/dequelabs/axe-core-npm/tree/develop/packages/playwright — automated partial accessibility checks.

**Only when relevant**

- React/Next website: `vercel-react-best-practices` and `vercel-composition-patterns` from https://github.com/vercel-labs/agent-skills. Do not mandate React/Next.js for brochure sites.
- Next.js 16+ with running dev server: `next-devtools-mcp` https://github.com/vercel/next-devtools-mcp.
- If existing deployment is Cloudflare: their MCP https://github.com/cloudflare/mcp-server-cloudflare with scoped credentials and approval.
- If using Figma: official Figma plugin/MCP only with a user-owned design workspace and explicit access. No default requirement.

### Installation notes (manual, after reviewing source)

- In Claude Code, use `/plugin` to find the official `frontend-design` plugin. Confirm the marketplace publisher.
- In Codex, use `/plugins` to find the official `build-web-apps` plugin. Availability may depend on product/configuration.
- For shared Agent Skills, the `npx skills` installer supports both Claude Code and Codex; review the repo and select the exact skills rather than installing the entire catalog:

  ```bash
  # Commands to run deliberately in a chosen website project folder.
  # Requires a supported Node.js version; check installer requirements first.
  npx skills add vercel-labs/agent-skills --list
  npx skills add vercel-labs/agent-skills --skill web-design-guidelines -a claude-code -a codex
  # Only when using React / Next.js:
  npx skills add vercel-labs/agent-skills --skill vercel-react-best-practices -a claude-code -a codex
  ```

- Our custom skills in `skills/web-*/SKILL.md` are *local content only* at this stage. To expose them in both agents, install via supported skill directories or `npx skills add ./skills` from a verified project root. Validate actual discovery on the Mac.
- Never copy an MCP config or use `curl | sh` install scripts without inspecting origin and permissions. Prefer pinning versions and limiting browser sessions to dedicated profiles.
- No credentials, deploy tokens, write-capable hosting MCPs or automatic website deployment are configured in this starter.

## Standard design and QA acceptance criteria

**Visual:** intentional palette, typography, real assets, coherent mobile layout, no overlaps or text clipping; no generic sections by default.

**Behavior:** primary CTA works; navigational links, media, downloads and forms operate; mobile menu and keyboard workflow are usable; sensible empty/loading/error states.

**Accessibility:** programmatic labels, focus visibility, semantics, contrast and reduced-motion behavior; automated axe scan plus keyboard/manual checks. Never claim full WCAG conformance solely from axe.

**Performance:** measured Lighthouse traces, sensible page-weight and asset handling; consider LCP/CLS/INP and slow connections; distinguish lab from field results. Don't invent scores.

**Trust:** accurate product functionality and licensing, clear download platform/version labels, no fabricated testimonials, appropriate metadata/SEO and privacy practices.

**Release:** owner-approved preview, recorded build/test report, deployment authorization, verified live links, rollback procedure. No automatic production writes.

## Technical layout

- `webstudio/site_audit.py`: v0.2 working **read-only** project inventory, not a real browser audit. Does not install, run builds, parse components, or contact the internet.
- `configs/web_team.json`: v0.2 working Roundtable roles, used with the existing CLI coordinator. Provider calls require `--run` and installed/authenticated Claude/Codex CLIs.
- `skills/web-*/SKILL.md`: six project-specific skill instruction files, **not yet installed into user Claude/Codex environments**.
- `docs/WEB_STUDIO_BRIEF_TEMPLATE.md`: versionable intake for a website project.
- SwiftUI Web Studio: in v0.2, local project folder picker, run read-only audit, preview/run website-specific Roundtable; no browser, live preview, or deployment yet.

### Local commands

```bash
python3 webstudio/site_audit.py --path /path/to/website
python3 webstudio/site_audit.py --path /path/to/website --json
python3 roundtable/team_runner.py --config configs/web_team.json --mode quick \
  --topic 'Propose three visually distinctive directions for my product website'
# Authenticated agent calls only after explicit consent:
python3 roundtable/team_runner.py --config configs/web_team.json --mode quick \
  --topic 'Plan an improved website for Publish Mode using real plugin screenshots' --run
```

## Scope discipline

This is for website development. iOS and an unrelated side project are excluded. Avoid vendor lock-in and unnecessary monthly subscriptions. Never let the Storage Guardian treat a web site's source files or unpublished assets as dispensable cache files.
