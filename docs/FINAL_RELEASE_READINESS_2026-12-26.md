# Maaref final release readiness — 2026-12-26

## Candidate identity
- Repository: `mohamed01111881242-jpg/Mohammed-power-steel-`
- PR: #51
- Branch: `promotion/restaurant-delivery-priority-sla-main-2026-12-26`
- Verified candidate head: `4a4a004430cdbc5388763619f767c9439581a915`
- PR state at review: open, draft, unmerged.
- Base: `main`.

## Exact-head automated evidence

| Check | Result | Evidence | Scope |
|---|---|---|---|
| Disposable Supabase full replay | PASS | [Run 52000896001](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52000896001) | 226 canonical migrations + 47 disposable-only bootstrap records; Auth signup/login; membership and tenant isolation; role/identity escalation guards; partner RPC permissions; priority/SLA/lock ordering; scheduler/runtime expiry; 10 concurrency rounds; exactly-one-winner acceptance race |
| Provider mobile browser smoke | PASS | [Run 52000892703](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52000892703) | Local unauthenticated portal load at 390x844; HTTP 200; expected title/inbox DOM; delivery navigation; no page errors or horizontal overflow |
| JavaScript validation | PASS | [Run 52000895961](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52000895961) | Static syntax/regression checks |
| Wrangler static dry-run | PASS | [Run 52000896005](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52000896005) | Packaging validation only; not a deploy |
| Cloudflare Workers Builds check | SUCCESS | Build `c48a35e4-5505-4b7f-8e10-09f48a0b625c` | Build check only; no production deployment claim |

## Release blockers / not yet proven

1. **Authenticated provider UI acceptance is not complete.** The browser smoke test is unauthenticated. Database integration tests prove that company A cannot read/respond for company B and vice versa, but the rendered provider portal has not yet been exercised with two independent authenticated sessions. The current `provider.html` hardcodes the hosted production Supabase URL/key; do not point automated test identities at production. A safe local-configurable test harness and seeded local-only inbox fixtures are required before browser acceptance.
2. **Physical Android acceptance is outstanding.** Existing APK artifacts and signatures do not prove installation, login, push/sound notifications, GPS/background behavior, or complete order lifecycle on real devices.
3. **Production migration reconciliation is not exhaustive.** Hosted history has 416 rows; filename-only comparison is insufficient. Several selected SQL bodies have been compared, with aliases, formatting-only matches, materially divergent support bodies, and recovered originals documented. Do not claim all 416 rows are content-matched.
4. **Commercial deltas are not release-ready.** Audit-trigger corrections, four-argument direct-tenant contact email separation, hardened license issuance, and add-on lifecycle remain absent or materially different in production. Add-on candidate contains a broad schema-wide revoke that must not be applied without a complete privilege inventory and regression coverage. See `COMMERCIAL_MIGRATION_DELTA_REVIEW_2026-12-26.md`.
5. **Production approval is separate.** No production DDL/DML, migration push, feature activation, PR merge, or production deployment is authorized by these test results.

## Release decision
**NOT READY FOR PRODUCTION RELEASE.** The exact candidate passes the automated disposable replay, static JavaScript checks, Wrangler dry-run, and Cloudflare build check. It is not yet a fully accepted commercial release because authenticated browser acceptance, physical Android acceptance, complete migration reconciliation, commercial-delta adoption/review, and explicit production approval remain open.

## Safety
All replay and Auth test accounts described above were created only in the disposable local Supabase environment. Production database access remained read-only. PR #51 remains draft/open/unmerged.

## Follow-up inspection: authenticated provider browser test feasibility

Inspected `provider.html`, `.github/workflows/provider-browser-preview.yml`, and `supabase/tests/account-auth-isolation.integration.mjs` on the current branch.

- The provider page currently hardcodes the hosted production Supabase URL and publishable key in its inline script.
- The existing browser preview workflow starts only a static HTTP server; it does not start local Supabase.
- The Auth integration script does provision three independent local identities (customer, provider A, provider B), creates two delivery-company organizations, and verifies membership isolation. It keeps its random password and access tokens inside the process and does not export browser credentials.
- Therefore the existing DB isolation test is valid, but it cannot safely be reused as an authenticated browser test without a deliberate test-only runtime configuration seam and a local-only browser session handoff.
- Do not solve this by adding test credentials to repository files, browser query parameters, CI artifacts, screenshots, or production Auth. The next implementation should let the browser test inject local Supabase config before app initialization and keep ephemeral credentials in process memory, then run two isolated browser contexts in the same disposable Supabase job.
- No application code was changed in this inspection. This remains an explicit release blocker, not a passed test.

## Authenticated provider UI isolation harness added

Implementation commits on the promotion branch:
- `fc64bcb7ca7c45b96d60b5e1bfa2610f463d1d1f`: provider portal accepts an injected Supabase config only when the URL is loopback HTTP; otherwise it retains the existing production URL and publishable key. No service-role key is read by browser code.
- `9a799456999c51ea6f4713ad84fbbe2cfdc7840d`: adds `supabase/tests/provider-authenticated-isolation.browser.mjs`. It provisions two disposable local Auth users and delivery-company tenants using service-role credentials in the Node test process, then opens separate Playwright browser contexts and signs in through the actual provider login form. It checks each workspace shows its own organization and that the other tenant's organization name is absent.
- `5279de03750f605eb6535976c114eacf2832c5d4`: wires Chromium installation and the authenticated browser test into the existing disposable full migration replay workflow; archives screenshots for seven days.

Validation status at documentation time:
- JavaScript validation for current head completed successfully.
- Full disposable replay workflow for current head was queued/pending; authenticated browser assertions have **not yet been reported as passed**.
- Existing static provider preview on preceding code head `fc64bcb7...` completed successfully; it is not a substitute for the new authenticated test.
- No production database access or writes were introduced by this harness. Production deployment and PR merge remain blocked pending all release gates and separate approval.
