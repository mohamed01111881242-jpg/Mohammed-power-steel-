# Main Branch Baseline and Digital Menu Delta

Date: 2026-12-23
Repository: `mohamed01111881242-jpg/Mohammed-power-steel-`

## Exact branch heads inspected

- `main`: `8b4b58cf3adba5b0e2ce67cdda487b2e03dabd57`
- `feature/maaref-commercial-platform`: `780b330f029c84805c6e12c17b2931bdcd16a4b6`

The recursive Git trees were inspected at these exact commits.

## Repository size and migration inventory

| Measure | main | Development branch |
|---|---:|---:|
| Tracked file entries (blobs) | 315 | 564 |
| `supabase/migrations/` files | 220 | 260 |
| GitHub Actions workflows | 10 | 13 |

The development tree contains every path present in the inspected main tree, plus additional paths. This is a path-presence comparison, not a claim that all shared files have identical contents.

## What main contains

Main is the existing Maaref multi-sector marketplace baseline. Its root includes:
- Core customer/provider/admin entry points: `index.html`, `customer.html`, `provider.html`, `admin.html`.
- Restaurant and delivery interfaces: `business-tools.html`, `restaurant.html`, `restaurant-checkout.html`, `courier.html`.
- Transport and other platform interfaces: `bus.html`, `bus-admin.html`, `bus-routes-admin.html`, `city-admin.html`, `ambassadors.html`, `qafla.html`, `support.html`, `supervisor.html`.
- Shared scripts for notifications, support, routing, AI widgets, PWA and platform runtime.
- `supabase/` setup, functions and 220 migration files.
- Documentation including release QA, notification setup, production-readiness notes and platform setup.

The main README describes customer requests, provider matching and offers, negotiation, restaurant menu/add-ons, delivery handoff and courier dispatch, AI assistance, notifications and role-based access. It explicitly warns that GitHub files and successful builds do not prove that migrations are applied or features are production-ready.

## Main's deployment workflow

The main `.github/workflows/deploy-pages.yml` deploys on pushes to main and also checks out:
- `integration/maaref-release` into `/preview/`
- `release/maaref-launch-2026-12-19` into `/preview-commercial/`

Therefore, a deployed Pages site can show preview content sourced from other branches. That does not mean those preview files are part of the main branch itself.

## Digital menu comparison

Present in main:
- `restaurant.html`
- `restaurant-checkout.html`
- The older restaurant/business-tools workflow.

Not present in main at the inspected commit:
- `storefront.html`
- `storefront.js`
- `digital-menu-manager.html`
- The dedicated `.github/workflows/test-digital-menu-static.yml`.

These four menu files exist on the development branch. The restaurant and checkout files also differ between the two branch heads; main does not contain the latest development checkout safeguards.

## Other notable development-only scope

The development branch additionally contains the commercial platform work, including:
- Tenant/reseller/company portals and control previews.
- Commercial owner and support workspaces.
- Commercial catalog, licensing, tenant memberships, branding, branches and public storefront migrations.
- Commercial role APK workflow and isolated/static test workflows.
- Digital-menu launch, add-on, branch permission, checkout integrity and security documents.

The development branch has 40 more migration files than main at the inspected heads. This count alone does not prove that those migrations are safe to replay or already applied to Supabase.

## Checkout safety checkpoint on development

The development checkout now writes a session-level `submitting` marker before the parent request insert. If the browser loses the response and cannot determine whether the server committed the order, it retains the marker and blocks a retry, including after reload. The marker is cleared only after item snapshots and handoff save complete.

Relevant development commits:
- `177499fce328ccecb1495a6a3a43eb0a886fd6a8` — persist a pre-insert attempt marker and retain ambiguous attempts.
- `1f5c40cd61f636619b3d821b14e68a288496256d` — block unresolved attempts across cart changes.
- `780b330f029c84805c6e12c17b2931bdcd16a4b6` — add CI assertions for the checkout retry guard.

This is browser-session protection only. It is not server-side idempotency and cannot guarantee deduplication across devices, cleared browser storage, or concurrent clients.

## Remaining blocker and release boundary

The next correct backend step is one authenticated atomic checkout RPC with:
- A customer-scoped unique idempotency key claimed server-side.
- Server-side menu, option and add-on lookup and price calculation.
- One transaction for the parent request, canonical item snapshots and private handoff.
- No customer-created delivery task; preserve the later restaurant-ready delivery workflow.
- Isolated rollback, retry, concurrency, RLS and tenant-boundary tests.

Do not write or apply speculative SQL while the authoritative historical migration chain and disposable PostgreSQL/RLS replay are unavailable. No production database change and no merge to main were made during this review.
