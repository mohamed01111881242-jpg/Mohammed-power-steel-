# Digital menu public-access contract — run result

Date: 2026-12-23
Branch: `feature/maaref-commercial-platform`
Test commit: `0fec200b23138e8608eae1334f9f72cf44ce0164`
Workflow run: [Disposable PostgreSQL RLS and notification-permission suite](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/51313059118)

## Result

**PASS** — the disposable PostgreSQL 17 job completed successfully. All five SQL checks succeeded, followed by cleanup and job completion: the core RLS contract, proposed-policy integration, commercial visibility migration smoke test, admin notification anonymous-ACL smoke test, and dedicated `notifications.send` permission smoke test.

The two menu integration fixtures now cover 11 synthetic restaurant/menu scenarios, including:
- listed standalone restaurant allowed;
- valid published/licensed commercial restaurant allowed even when stored as `account_type='company'` and `is_listed=false`;
- unlisted standalone restaurant denied;
- unpublished tenant denied;
- expired license denied;
- suspended tenant denied;
- inactive tenant link denied;
- inactive branch denied;
- unavailable menu item denied;
- a restaurant with multiple tenant relationships remains visible when one complete active/published/licensed relationship is valid;
- an active commercial branch is publicly readable only when its tenant is active, published and licensed.

## Root cause of earlier red runs

The unexpected `suspended` item was caused by a missing synthetic `tenant_organization_links` row in the test fixture. Without that row, the fixture classified the restaurant as standalone, which correctly allowed it under the standalone rule. The fixture was corrected to include the suspended tenant relationship; the policy predicate did not need to be weakened.

## What this proves — and does not prove

This proves that the **synthetic contract predicate**, proposed-policy integration, commercial visibility migration source patch, notification ACL proposal, and dedicated notification-send permission proposal behave as expected under PostgreSQL 17 with a real `anon` role and RLS enabled.

It does not prove:
- the live Supabase table policy has been changed;
- the proposed SQL has been applied to production;
- the synthetic fixture is a full replay of the live schema;
- the public REST endpoint has been exercised against a real tenant.

The live production policy still grants `anon` SELECT on `public.restaurant_menu_items` with the legacy listed-restaurant condition. The commercial-vs-standalone split remains a proposal at `supabase/proposed/20261223_digital_menu_public_access_split.sql`. The latest test includes company-backed restaurant units and confirms the proposed commercial path does not depend on `is_listed`.

## Next gate

Next, test the proposal against an isolated replay of the actual relevant production migrations and policies, then test direct anonymous REST reads and the existing public storefront RPC together. The production migration history is currently four migrations behind the development branch; see `supabase/audits/commercial-production-migration-gap-20261223.md`. Only after that review should a production migration be considered.

## Safety

No production DDL/DML, no production grants or policies changed, and no merge to `main`.
