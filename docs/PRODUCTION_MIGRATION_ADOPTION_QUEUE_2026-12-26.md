# Production migration reconciliation and adoption queue — 2026-12-26

## Scope and safety
- Production project inspected read-only: `llkxjglbxxsrhagjfhqx`.
- Promotion PR: #51, head `20d342904b56a5a7d045eb9d8d69e6d7cef3c552`, still draft/open/unmerged at time of inspection.
- Hosted migration history: 416 records; current promotion branch: 226 SQL migration files.
- This is an adoption queue for confirmed absent capabilities, not a claim that every one of the 416 historical records has been content-matched. Filename-only differences are not treated as missing migrations.
- No production DDL/DML, migration push, feature enablement, deployment, or merge was performed.

## Reconciliation findings

### A. Support
- Production contains the principal support objects: `public.support_cases`, `public.support_case_messages`, `public.support_case_assignment_history`, and support routines including `support_claim_case`, `support_list_queue`, `support_reply_case`, `support_escalate_overdue_cases`, assignment-history and quality-metric routines.
- The commercial support schema is also present: `commercial.support_cases`, `commercial.support_case_messages`, `commercial.support_case_audit`, `commercial.support_staff`, `commercial.support_notifications`, and `commercial.support_assist_sessions`.
- The historical support chain is recorded in hosted migration history under shifted version/name pairs. Earlier direct SQL-body sampling found: 8 exact normalized matches, 2 formatting-only differences, 2 genuinely divergent bodies, and 1 repository file that was comments-only while hosted history contained executable SQL.
- The three exact hosted originals already recovered are archived under `supabase/recovered-migrations/` and deliberately are NOT active migrations:
  - hosted `20261213151504` — restaurant delivery partner handoff source
  - hosted `20261213170030` — support reply notifications
  - hosted `20261213164259` — unified support ticketing/assignment
- Support chain disposition: do not replay it wholesale. Resolve the divergent originals and verify the exact hosted body/version lineage before any future branch repair. Support capability presence is not evidence that every historical source file in the promotion branch is canonical.

### B. Restaurant delivery
- Production has the established restaurant/delivery tables and routines, including `public.restaurant_external_delivery_dispatch`, `public.restaurant_delivery_partners`, `public.list_external_delivery_partner_requests`, and `public.respond_external_delivery_request`.
- The new three-minute partner SLA is NOT deployed: `turn_started_at`, `response_deadline_at`, `public.list_external_delivery_partner_requests_sla`, and cron job `maaref-restaurant-partner-three-minute-sla` were absent in the read-only production inspection.
- Confirmed not-yet-applied promotion candidates (ordered):
  1. `20261226003200_enforce_restaurant_partner_priority_in_response_rpc.sql`
  2. `20261226010000_restaurant_delivery_partner_three_minute_sla.sql`
  3. `20261226020000_serialize_restaurant_delivery_partner_responses.sql`
- These must be reviewed/replayed as one dependency-ordered candidate set on disposable PostgreSQL. Existing isolated CI evidence for the candidate chain passed on the then-verified commit; rerun on the exact current head before approval. Production remains unchanged.

### C. Recurring bus commute
- Production catalog inspection previously found no `bus_commute_*` tables or matching commute RPCs.
- Confirmed absent core source candidates in the repository:
  1. `20261216153000_bus_recurring_commute_foundation.sql`
  2. `20261216154500_bus_commute_schedule_rpcs.sql`
  3. `20261216160000_bus_commute_driver_allocation_response.sql`
  4. `20261216161000_bus_commute_group_requests_and_offers.sql`
- These are actual missing capability candidates, not aliases inferred from filename mismatch. Keep them out of production until disposable replay, RLS/tenant isolation, driver acceptance race, capacity/seat invariants, timeout-worker, and requester/driver workflow tests pass.
- Later bus-commute additions present on the promotion branch (allocation recovery, admin controls, requester tracking, same-date passenger guard, requester management) must be treated as a second dependency layer, not applied before the four foundations. Verify their exact filenames and dependencies in the isolated replay plan.

### D. Sports booking
- Production catalog inspection found no sports facility/court/booking tables or sports booking routines.
- Historical repository branch contains two candidate migrations:
  - `20261226130000_sports_facility_booking_core.sql`
  - `20261226140000_sports_booking_notifications.sql`
- They are not part of the current PR #51 promotion branch. Treat them as a separate feature track; do not add them to the restaurant-delivery promotion without a distinct scope decision. Require disposable replay, tenant isolation, overlapping-slot concurrency, cancellation/refund-state rules, and notification delivery tests.

### E. Commercial platform
- Production already contains the core commercial model and capabilities: `commercial.business_tenants`, `commercial.products`, `commercial.resellers`, `commercial.tenant_branches`, `commercial.tenant_memberships`, branding/licensing/finance/support tables, and representative owner/reseller/tenant RPCs.
- Therefore the commercial historical migration filenames must not be bulk-applied based on the 20261219 vs 20261218 timestamp/name differences. Existing schema objects indicate the core commercial foundation is present.
- A specific gap remains: `commercial.addon_requests` and its key add-on lifecycle RPCs were absent in the earlier read-only inspection. No verified canonical migration source for that gap has yet been established. Do not invent SQL or create a new migration under an assumed historical version. Recover the original migration from the historical branch/commit or formally design a new forward migration with explicit review and tests.

## Ordered adoption and test plan

1. **Freeze source lineage:** map each hosted version to the original SQL body and a canonical repository path. Mark each as exact, whitespace-only, divergent, absent-from-repo, or baseline/manual. Never equate filename-only mismatch with unapplied.
2. **Resolve support divergences:** compare the full hosted SQL bodies for the two divergent support migrations against the historical commercial branch and recovered archive; keep recovered originals outside `supabase/migrations/` until the version lineage is proven.
3. **Restaurant SLA candidate:** replay the three ordered migrations on disposable PostgreSQL; run permission/tenant-isolation checks, parent-before-child lock ordering, 10+ concurrent rounds, exactly-one-winner acceptance race, three-minute SLA activation/expiry, scheduler authorization, and UI countdown regression. Re-run all checks on exact PR head.
4. **Bus commute as separate candidate:** replay the four foundation migrations, then dependent layers in order; test tenant isolation, schedule creation, driver offers/accept/decline/timeouts, capacity and duplicate passenger guards, same-date rules, admin controls, requester tracking, and concurrency.
5. **Sports as separate candidate:** replay core before notification migration; test tenant isolation, slot overlap races, booking state transitions, cancellation behavior, and notification permissions/delivery.
6. **Commercial add-on gap:** recover authoritative source or write a new forward migration only after schema contract, role matrix, idempotency, audit trail, reseller/tenant isolation, and lifecycle tests are specified.
7. **Release gate:** require exact-head CI green, reviewed SQL diff, disposable replay evidence, read-only production preflight, rollback plan, and a separate explicit production approval. Only then consider deployment.

## Current actionable missing list (confirmed absent in production)
- Restaurant partner priority/SLA/serialization: 3 candidate migrations listed above.
- Recurring bus commute foundation: 4 candidate migrations listed above.
- Sports facility booking: 2 candidate migrations on a separate historical branch, outside PR #51.
- Commercial add-on request lifecycle: missing objects confirmed earlier, but canonical source/migration not yet identified; not ready for adoption.

## Explicitly not classified as missing
- Existing public support and commercial support capabilities.
- Existing core commercial tenant/reseller/catalog/licensing/finance model.
- Existing restaurant menu/order/delivery base.
- Any migration whose only discrepancy is a renamed or shifted timestamp/version until its SQL body and effects are checked.
