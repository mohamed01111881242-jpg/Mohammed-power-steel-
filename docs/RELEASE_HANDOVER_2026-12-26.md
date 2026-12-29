# Maaref — Release Handover
Date: 2026-12-26
Promotion PR: https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/pull/51
Branch: `promotion/restaurant-delivery-priority-sla-main-2026-12-26`
Application verification baseline: `56dbdfcb9fb511a418817b5b874cb20f70b7223e`

## Handover status
**Engineering candidate; not approved for production launch.** PR #51 is draft/open/unmerged. This document records verified work and the exact remaining release gates. A successful isolated test is not evidence of a production rollout or a real-device acceptance test.

## Verified on the application baseline
- JavaScript validation: GitHub Actions run 51997965307 — success.
- Cloudflare Workers static package validation: run 51997965349 — success. This is not a Cloudflare deployment.
- Atomic restaurant checkout isolated PostgreSQL suite: run 51997959731 — success.
- Main-based disposable migration replay: run 51997737826 — success on the same 226-migration set (226 canonical migrations + 47 disposable bootstrap records). This replay was performed on commit f268621728092beb2dfb920ed81ee3dd643c1f09; later checkout changes did not modify that migration set.
- Atomic checkout client uses the single `create_food_order_atomic_v2` RPC, stable session idempotency, server-authoritative menu pricing, and retains cart/key on ambiguous failure.
- `ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false`: customer checkout is intentionally blocked before any order write.
- Disposable tests cover standalone marketplace access, fail-closed commercial tenant licensing/pilot checks, global feature gating, rollback, idempotency, anonymous EXECUTE denial, RLS boundaries, and concurrent duplicate submission.

## APK build outputs (build/signature verification only)
- Main app: workflow run 51994554591; signed release artifact SHA-256 `321309f9f0a42c4ee1d653c3a11661b02e5c4b2e2b1c9da15691d24a3d07532e`.
- Courier app: workflow run 51994561170; artifact SHA-256 `6da3efd0b40c54d7d90b7bd1ee9e44d14a64805b58af236bf27b71d03f77e11`.
- Supervisor app: workflow run 51994567871; artifact SHA-256 `e0b00764a3a3bf07fa88d2b030cc710092b8292a64a77851e2e07ecb8fe07fed`.
- APK signatures/build outputs were checked; installation, login, notifications, GPS/background behavior, and end-to-end use have **not** been accepted on physical Android devices.

## Production observations (read-only)
- Hosted production does not yet contain the proposed atomic checkout migration/RPC; do not enable the checkout client flag.
- The three-minute restaurant delivery partner SLA schema/RPC/cron are not deployed in hosted production.
- Production migration history contains 416 rows and requires content-level reconciliation against repository history; filename-only differences are not proof of missing migrations.
- No production schema/data writes, migrations, feature enablement, merge, or deployment were performed.

## Required release gates — in order
1. Complete and review content-level production migration-history reconciliation; identify the exact forward migrations and dependencies.
2. Owner approval for the specific production schema changes. Only then schedule a separately controlled migration execution with preflight, backup/rollback plan, and post-apply verification.
3. Verify the atomic checkout RPC and partner SLA on an approved staging/production-like environment with authenticated customer, restaurant, partner, and courier sessions; confirm tenant isolation and duplicate-order behavior.
4. Run physical Android acceptance tests for main, courier, and supervisor apps: install, sign-in, role/tenant isolation, push/sound notifications, GPS, background/terminated behavior, and order lifecycle.
5. Obtain separate owner approval to enable the checkout release flag.
6. Obtain separate owner approval to merge PR #51 and deploy. Do not infer either approval from this handover document.

## Current decision
**Do not accept as commercially live yet.** Accept only as a verified engineering candidate with isolated test evidence. Customer checkout remains fail-closed until all release gates are completed and separately approved.
