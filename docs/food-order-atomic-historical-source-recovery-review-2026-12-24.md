# Historical Atomic Food Checkout Source Recovery Review

Date: 2026-12-24
Target branch: `feature/maaref-commercial-platform`
Recovered source branch: `release/maaref-launch-2026-12-19`
Production project: `llkxjglbxxsrhagjfhqx`

## Recovery result

A historical migration source was recovered from the release branch:

- `supabase/migrations/20261219000300_atomic_food_order_creation.sql`
- Source branch: `release/maaref-launch-2026-12-19`
- Source file: https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/blob/release/maaref-launch-2026-12-19/supabase/migrations/20261219000300_atomic_food_order_creation.sql

This file creates `public.food_order_submission_keys` and defines `public.create_food_order_atomic(...)`. It is a genuine historical source, not newly invented SQL. It is not present in the current development branch or the live database catalog checked on 2026-12-24.

## What the recovered source does

The historical function:
- authenticates with `auth.uid()`;
- serializes same-key requests with an advisory transaction lock;
- inserts a parent `food_order`, order item snapshots and delivery handoff in one transaction;
- looks up menu items and prices from the restaurant catalog;
- validates selected variants and add-ons;
- uses the existing 8-argument `save_food_order_handoff` overload;
- revokes public/anonymous execution and grants execution to authenticated users.

This is useful source recovery and a starting point for review, not approval to deploy.

## Blocking defects / contract gaps found

1. **No payload fingerprint for retries.** If a key already exists for the same user, the function returns its request ID without proving the retry payload matches the original payload. A different cart or handoff reusing the key can be silently treated as the original order. The required contract is same key + same normalized payload returns the original result; same key + different payload must conflict.
2. **No commercial tenant/branch validation.** The function checks that the restaurant is listed and of type restaurant, but does not resolve an active `commercial.business_tenants` record, active `tenant_organization_links` / `tenant_branches` mapping, publication state, or applicable license/entitlement. It therefore does not satisfy the current commercial menu tenant boundary.
3. **Caller-supplied customer organization.** It checks membership and account type, but does not bind the selected customer organization to a tenant-owned customer context. This requires a reviewed server-side ownership rule; do not trust a tenant identifier from the client.
4. **Catalog JSON is validated incompletely.** The function assumes option/add-on entries are well-formed objects/strings in places. The current catalog contract must be verified against the exact menu-write path, with malformed entries rejected safely.
5. **Expected-price inputs are still accepted.** They are checked against canonical prices, which is useful for stale-cart feedback, but the final canonical price must remain database-derived. The client values must never be used as the source of truth.
6. **Source migration replay is incomplete.** The historical migration depends on the live `restaurant_order_items` relation and its RLS/constraints, but the original CREATE TABLE migration for `restaurant_order_items` and `restaurant_order_operations` has not yet been recovered from the current branch, release branch, or starter schema files inspected.
7. **No isolated runtime evidence.** The historical function has not been replayed and tested against a disposable Supabase/PostgreSQL schema with the current live constraints, policies, triggers and dependent delivery functions.

## Current live catalog confirmation (read-only)

The 2026-12-24 read-only inspection confirms:
- `public.food_order_submission_keys` is absent.
- `public.create_food_order_atomic` is absent.
- `public.restaurant_order_items` exists and contains canonical snapshot columns (`request_id`, `restaurant_organization_id`, `menu_item_id`, `item_name`, `variant_name`, `quantity`, `unit_price_egp`, `addons`, `extras_total_egp`, `line_total_egp`).
- Existing RLS allows customer insertion only when the request is a food order, targeted to the same restaurant, and created by an authorized customer-organization member; it does not enforce authoritative catalog prices.
- Existing line constraints validate nonnegative values and arithmetic consistency, but do not establish that the price/options/add-ons are the current catalog values.
- The restaurant-ready workflow is separate: delivery task creation occurs later, after the order is ready. Customer checkout must not create or dispatch that task.

No production rows, schema, policies, functions, grants, triggers or migration ledger entries were changed.

## Decision

Do not restore or apply the historical migration unchanged. Preserve it as a recovered source and complete the following before proposing a corrected migration:

1. Recover exact original CREATE TABLE / RLS / trigger / index sources for `restaurant_order_items` and `restaurant_order_operations`, or obtain a canonical schema export from the owner.
2. Reconcile the migration ledger and duplicate/missing source history; do not manually edit the ledger or retimestamp files.
3. Define a customer-scoped idempotency registry that stores a normalized payload hash and committed request ID. Same key/different hash must raise a conflict.
4. Resolve tenant, active branch, publication and license server-side from canonical commercial tables.
5. Review menu option/add-on JSON schema and price calculation against the actual menu management write contract.
6. Replay on an isolated disposable PostgreSQL/Supabase environment and test concurrency, rollback, duplicate retries, changed payload, stale prices, invalid add-ons, tenant isolation, handoff privacy and the later ready-order delivery flow.
7. Only after all gates pass, prepare a reviewed migration and frontend RPC cutover. Do not deploy to production or merge to `main` without explicit approval.

## Release status

Atomic customer food checkout remains a hard release blocker. The historical source recovery reduces the uncertainty but does not make the checkout commercially safe or production-ready.


## Free-only execution path (2026-12-24)

No paid Supabase branch or paid database is required for the next engineering steps. The repository already uses disposable PostgreSQL services in GitHub Actions (for example, the isolated menu-category workflow). The intended free-tier-compatible sequence is:

1. Keep all changes on `feature/maaref-commercial-platform`; never target `main` during this work.
2. Use an ephemeral PostgreSQL service in GitHub Actions for fixture-based SQL tests. It is created for the job and discarded afterward; it is not connected to the production Supabase project.
3. Do not replay the recovered atomic function against a hand-written approximation of the missing order tables. Such a fixture could test a model, but would not prove compatibility with the real production schema.
4. Before the real replay, recover the exact historical definitions for `restaurant_order_items` and `restaurant_order_operations`, including constraints, indexes, RLS policies, grants and triggers. If unavailable, obtain a canonical schema export from the owner.
5. In the corrected atomic function, resolve eligibility server-side: an active commercial tenant, an active tenant-to-restaurant/branch link, a published branch/menu, a valid product/license entitlement, and `restaurants.max > 0`. Never accept client-supplied tenant or entitlement IDs as authorization.
6. Treat `commercial_public_tenant_storefront` only as public storefront data, not as proof that a customer is authorized to submit an order.

The free CI runner can validate source and isolated fixtures, but until the missing canonical schema is recovered it cannot honestly provide an end-to-end replay of the real atomic checkout. GitHub Actions usage remains subject to the account's included-minute limits.


## Latest free-tier CI verification (2026-12-24)

The following runs completed successfully on development commit `c2f39f1d627cd8a6a380ee0137543abeb2bfa079`:

- Digital menu static validation, run **83**: [GitHub Actions run](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/51505268833). The `validate-menu-scripts` job passed, including standalone and inline JavaScript syntax, menu option/add-on limits, checkout retry-protection invariants, separation of food checkout from ready-state delivery, published-menu cart revalidation, recovered-source safety, explicit food-order release gates, menu-manager release gates, and menu-category migration contract checks.
- Isolated commercial support preview deployment, run **1091**: [GitHub Actions run](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/51505268731), completed successfully.

These results confirm the static validation and preview deployment only. They do **not** constitute a PostgreSQL integration run of the real food-order schema, a live checkout test, or authorization/rollback proof.

The recursive development tree still contains no original migration file for ledger versions `20261213143635` or `20261214084519`. The recovered historical atomic SQL remains unsuitable for deployment because its retry key is not payload-bound and it lacks the current commercial tenant/branch/license checks. No safe checkout RPC cutover can be made until the original table-definition source or a trusted canonical schema export is available.

## Immediate next engineering gate

1. Obtain the original migration SQL or a trusted schema export that includes the complete definitions and access behavior for `restaurant_order_items` and `restaurant_order_operations`.
2. Build the disposable PostgreSQL integration fixture from that authoritative source and its required parent dependencies—not from guessed tables.
3. Implement the corrected payload-fingerprint idempotency and server-side tenant/branch/license/menu-price resolution.
4. Test same-key/same-payload retry, same-key/different-payload conflict, concurrent duplicate submissions, rollback after each write stage, cross-tenant denial, revoked entitlement, stale/forged prices, and restaurant-ready delivery handoff.
5. Keep the browser's existing multi-write checkout disabled for commercial release until the RPC passes those tests and a reviewed cutover is approved.

No paid service, paid Supabase branch, production write, or `main` change was used for this verification.
