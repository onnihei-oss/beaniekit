---
name: web-release
description: Prepare, safely preview and validate a website release, DNS or hosting change, with human authorization, deployment checks and rollback instructions.
---

# BeanieKit · Website Release

No deployment, DNS mutation, secret handling or production data changes without explicit owner approval and scoped credentials.

## Release checklist

1. Inventory current host, static/app stack, DNS, domain, environment variables and a known-good version. Do not print secrets.
2. Build with the repo's documented commands in a clean environment.
3. Run project unit/e2e tests, accessibility checks, responsive screenshots, Lighthouse and basic navigation/link checks as available.
4. Produce a preview deployment only if authorized. Verify it before promoting to production.
5. Check security headers, redirects, caching, robots/sitemap, social cards, 404 pages and optional analytics consent/privacy.
6. Identify the exact release identifier, changed files, operator approval, safe rollback mechanism and post-deploy smoke test.
7. After approval, release through selected platform (server/Docker, Cloudflare, Vercel, etc.) and verify live routes.

Never assume the user's existing self-hosted sites should be migrated to SaaS. Prefer minimal recurring cost and clear owner control. Report deployments as not run unless actually executed.
