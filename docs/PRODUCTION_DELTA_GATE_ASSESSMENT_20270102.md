# Production Delta Gate Assessment — 2027-01-02

## Scope and safety
This assessment records read-only observations from the active Supabase production project and repository state. No production DDL, DML, grants, auth settings, migrations, deployment, or feature flags were changed.

## Verified production observations

### Restaurant external delivery dispatch
- `public.restaurant_external_delivery_dispatch` exists.
- Its live status check currently permits only `pending`, `accepted`, `rejected`, and `cancelled`; `expired` is not permitted.
- A unique constraint exists on `(delivery_request_id, delivery_organization_id)`.
- A partner priority check exists for values 1 through 20.
- The inspected live table does not expose `turn_started_at` or `response_deadline_at`.
- The earlier production catalog inspection found no SLA listing RPC and no scheduled three-minute SLA job.
- Therefore the three-minute partner-turn workflow is PARTIAL, not safe to apply as an isolated migration. The full function bodies, lock order, RLS, grants, and scheduler behavior must be reconciled and tested together.

### Bus
- Existing production bus objects include routes, stops, trips, bookings, driver profiles, dispatch attempts, fare rules, waitlist, and support objects.
- No `bus_commute_*` tables or matching RPCs were found in the inspected catalog.
- This indicates a separate recurring-commute capability gap; it does not mean the existing bus booking system is absent.

### Commercial add-ons
- Production has commercial tenant, license, entitlement, branding, branch, membership, and organization-link tables.
- No `commercial.addon_requests` table or matching add-on lifecycle RPCs were found in the inspected catalog.
- Add-on lifecycle should be delivered as a new forward-only feature, not by replaying historical migrations blindly.

### Security review
- Supabase advisor reported one anonymous-executable SECURITY DEFINER storefront RPC: `public.commercial_public_tenant_storefront(text,text)`.
- Its current ACL includes anon and authenticated. The function appears designed to serve public tenant storefront data, so revoking access without a contract and regression test could break public menus. Review returned fields, tenant/license filtering, and grants before changing anything.
- Advisor also reported leaked-password protection disabled and 303 authenticated-executable SECURITY DEFINER functions. These are review queues, not proof that every function is exploitable. Classify by intended caller and enforce least privilege in targeted changes only.

## Release decisions
1. Do not apply the three-minute delivery SLA migrations until the full live function definitions and the migration chain have been reconciled and replayed together against a production-shaped disposable database.
2. Implement recurring bus commute as an additive, isolated migration set with capacity, allocation uniqueness, offer expiry, tenant isolation, and concurrency tests.
3. Implement commercial add-on request lifecycle as an additive migration set with tenant-scoped RLS, explicit state transitions, audit trail, and role-specific RPC grants.
4. Keep sports isolated and hidden from public discovery until its independent release gates pass.
5. Keep restaurant/order/delivery release independent from sports.
6. Do not merge or deploy this audit branch as a production change. It is documentation only.

## Remaining evidence required before production
- Body-level reconciliation of every relevant repository migration against live catalog and live function definitions, including exact/equivalent/partial/missing/conflicting classifications.
- Disposable database replay from a production schema snapshot or equivalent sanitized schema baseline.
- Proof of backup availability and a separately executed restore drill.
- Browser/device acceptance for customer, restaurant, and courier flows.
- Verified real notification provider delivery and operational monitoring/rollback evidence.

## Current state
- PR #137 remains open and Draft; it is not merged.
- The inspected production project was not modified.
- CI success on disposable databases is not production readiness.


## Deeper read-only restaurant SLA reconciliation (2027-01-02)

The three candidate migrations were fetched from `main` and read in full. The live production function body and relevant catalog objects were then inspected with SELECT-only queries.

### Live facts confirmed
- The live response RPC is SECURITY DEFINER and currently locks the parent `service_requests` row, then locks only the responding dispatch row. It does not lock the complete partner queue in deterministic priority order.
- The live body has no three-minute deadline or active-turn validation and does not enforce partner priority before acceptance.
- The dispatch table has RLS enabled; authenticated has no direct SELECT/INSERT/UPDATE table privilege. Service role has SELECT.
- The live status constraint still excludes `expired`; both SLA timestamp columns are absent.
- The cron schema and `cron.schedule` overloads exist, but the named SLA job is absent.
- `private.has_org_role(uuid,text[])` and `private.dispatch_ready_restaurant_food_order(uuid)` exist. The live private dispatcher is owned by postgres and has no authenticated grant.
- The public response RPC currently grants EXECUTE to authenticated and service_role, not anon. This differs from the proposed migration's explicit ACL normalization and must be accounted for in the final ACL test.
- No direct RLS policies were returned for the dispatch table. Since authenticated has no direct table privileges, dashboard access must remain through the intended RPC contract; do not add broad table policies as a shortcut.

### Candidate migration review
- The three migrations are order-dependent: priority enforcement, SLA schema/wrapper/scheduler, then parent-first serialization wrapper. They must be replayed together, not cherry-picked.
- Migration 3 addresses the lock-order inversion risk by locking the parent before invoking the preserved private implementation. The preserved implementation must be proven to be the expected version after the schema move/rename.
- The SLA refresher and public wrapper call each other indirectly through the preserved response implementation and dispatcher; behavioral tests must verify rejection advances the next eligible partner, timeout advances the queue, and a free Maaref courier still has precedence.
- The list RPC exposes pickup/dropoff coordinates only during the active turn; verify this privacy boundary with authenticated fixtures for active, waiting, expired, and accepted dispatches.
- The cron job's actual execution role, schedule cadence, failure visibility, and duplicate-job behavior need verification on the disposable target. Presence of `cron.schedule` alone is not proof that the job will run successfully.
- A read-only catalog assertion script was added at `supabase/tests/restaurant_delivery_partner_sla_catalog_assertions.sql`. It checks schema, RLS, key function presence, grants, wrapper wiring, and active cron job after replay. It is not a substitute for concurrency/behavioral fixture tests.

### CI evidence update (2027-01-02)
The PR #138 head commit `7a317f6ae1e867048845808f374ea0e64c541f4a` was validated by GitHub Actions run `53223190119` (pull-request event). The run completed successfully and included:
- full candidate migration replay and migration-count assertion;
- restaurant atomic checkout and tenant/Auth isolation acceptance;
- fail-closed feature controls, membership role guards, and restaurant delivery-partner permission/tenant checks;
- partner priority and parent-before-child lock-order contracts;
- SLA catalog/RLS/grant assertions;
- runtime three-minute SLA activation, queued-partner waiting, expiry advancement, and address privacy checks;
- bus route booking ACL/capacity-lock contract;
- ten rounds of real concurrent partner responses and simultaneous acceptance with one winner/one offer.

This is meaningful disposable-database evidence for the tested commit. It does not establish that all 16 planned SLA cases pass, nor that the live production schema is safe to migrate. The PR #138 branch is also one commit behind the current PR #137 head because PR #137 received a later documentation-only commit; this dependency synchronization remains open.

### Current decision
Do not apply these migrations to production. The passing CI run covers the listed cases only. The remaining behavioral gaps include equal-priority FIFO, destination coverage edge cases, rejection advancing the next turn, invalid/expired quote behavior, free-courier precedence, same-company duplicate response idempotency, wrong-company/unauthenticated access, repeated scheduler idempotency, and cancelled/completed request behavior. The production function/ACL/catalog reconciliation, approved baseline replay, backup/restore proof, and device/browser acceptance also remain release gates.


## Behavioral test plan status
A dedicated plan exists at `docs/RESTAURANT_PARTNER_SLA_BEHAVIORAL_TEST_PLAN_20270102.md`. It defines 16 required cases. The CI evidence above closes a subset of those cases; the remaining cases are still open. Do not describe the full 16-case matrix as passed.
