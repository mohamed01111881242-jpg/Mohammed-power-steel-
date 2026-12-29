# Restaurant handoff live-schema drift review — 2026-12-28

## Scope and safety

Read-only inspection of the connected production PostgreSQL catalog and migration ledger, plus source review of PR #64 branch `recovery/restaurant-order-operations-source-2026-12-27`.

No production rows, schema, functions, triggers, grants, or migration records were changed. No production migration was applied. PR #64 remains Draft and must not be merged or deployed on the evidence currently available.

## Production facts verified by read-only catalog queries

- Migration version `20261214084519` is recorded in `supabase_migrations.schema_migrations`.
- `public.restaurant_order_operations`, `public.restaurant_external_delivery_dispatch`, `public.list_restaurant_orders(uuid,integer)`, `public.update_restaurant_order_stage(uuid,uuid,text,integer,text)`, and `public.create_restaurant_food_order_delivery_request(...)` exist.
- Migration version `20261227090000` is **not** recorded as applied.
- The live private handoff function is materially different from the PR #64 candidate:
  - It accepts food orders in `open` or `in_progress` only when the restaurant operation row is `ready`.
  - It requires persisted restaurant order items.
  - It derives route type from `private.normalize_maaref_city` and the persisted customer handoff city (with a legacy fallback only when that city is null).
  - It invokes `private.dispatch_ready_restaurant_food_order` after persisting the delivery route and handoff.
- The live dispatcher independently checks that the parent food order is ready, validates route coordinates, offers the task to eligible Maaref free couriers first, and only releases the company-partner lane as fallback when no eligible free courier remains.
- The live `service_requests` restaurant dispatch trigger inspected is `AFTER INSERT`, not the PR candidate's replacement trigger on insert and selected updates.

## PR #64 candidate risks

The proposed `20261227090000_repair_restaurant_food_delivery_handoff.sql` currently:
- selects only parent orders with status `in_progress`, but does not verify the restaurant kitchen operation is `ready` or that order items exist;
- changes/creates the child request and relies on `enqueue_restaurant_external_delivery_partners()` to enqueue partner companies;
- does not call the live `private.dispatch_ready_restaurant_food_order` helper;
- replaces the restaurant dispatch trigger with an insert-or-update trigger that may enqueue company partners before the live Maaref-free-courier-first dispatch policy runs.

This is a potential regression in the delivery priority policy and is a release blocker. Do not apply the candidate migration or merge PR #64 until its exact canonical source and intended behavior are reconciled with the live catalog.

## Additional candidate guard

The PR #64 branch now rejects a client-supplied dropoff city that differs from the persisted customer handoff city and derives the route city from the persisted handoff. A regression case was added for the mismatch. This is a branch-only safety guard; it does **not** make the candidate migration production-equivalent or release-ready.

## Required next steps

1. Recover the canonical source migration(s) or approved change record that produced the live private handoff and dispatch functions.
2. Compare the complete live definitions, dependent functions, trigger definitions, grants, and RLS policies with the recovered source.
3. Rework the PR #64 candidate to preserve kitchen-ready gating, persisted item checks, Maaref free-courier-first dispatch, partner fallback ordering, and route/handoff idempotency.
4. Run the full disposable PostgreSQL migration replay and delivery lifecycle/concurrency tests after source reconciliation.
5. Keep production read-only and PR #64 Draft until all evidence is complete and the user separately approves any deployment.
