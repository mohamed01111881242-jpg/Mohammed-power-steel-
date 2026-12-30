# Production Schema Reconciliation — Read-only Findings
Date: 2026-12-26
Project: `llkxjglbxxsrhagjfhqx`
PR: https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/pull/51

## Scope and safety
This is a read-only catalog and migration-history inspection. No production DDL/DML, migration application, feature enablement, merge, or deployment was performed. Presence of an object is not proof that its full migration content, policies, grants, triggers, or data backfill matches a repository file.

## Migration inventory snapshot
- Hosted `supabase_migrations.schema_migrations`: 416 records; latest version observed `20261225181048`.
- Current promotion branch: 226 SQL migration files.
- Direct comparison of hosted migration `name` to repository filename stem: 180 matches, 234 hosted names without direct filename match, and 46 repository files without direct hosted-name match.
- This is a filename-level inventory only. Timestamp aliases, renamed migrations, duplicate historical versions, and manual/baseline provisioning can explain differences. The unmatched counts are **not** a list of migrations to apply.
- A separate historical commercial branch contains 43 migration files not present by filename on the promotion branch. A separate sports/bus branch contains 9 additional files. These branch-only files must be content- and object-reconciled before cherry-picking or applying anything.

## Commercial foundation: confirmed present by live catalog
The following objects were observed in production under schema `commercial`:
- Core catalog/licensing: `products`, `product_plans`, `plan_entitlements`, `resellers`, `reseller_product_grants`, `business_tenants`, `tenant_licenses`, `license_entitlements`, `audit_log`.
- Tenant and operating structure: `tenant_memberships`, `tenant_branches`, `tenant_branding`.
- Finance: `reseller_financial_terms`, `invoices`, `collection_reports`, `settlement_records`, `financial_ledger`.
- Support: `support_staff`, `support_cases`, `support_case_messages`, `support_case_audit`, `support_assist_sessions`.

Representative public RPCs also exist in production, including reseller status/collection controls, reseller tenant creation, invoice issue/collection reporting, commercial support create/dashboard, tenant dashboard/branding, and tenant branch creation. This confirms the commercial foundation is not wholly absent, despite filename differences.

## Specific confirmed gaps by object name
Read-only catalog checks found these expected objects absent:
- Commercial add-on request lifecycle: `commercial.addon_requests`, `public.commercial_tenant_list_addon_catalog`, `public.commercial_tenant_submit_addon_request`, and `public.commercial_owner_activate_addon_request`.
- Sports facility booking foundation: `public.sports_facilities`, `public.sports_courts`, `public.sports_bookings`, and `public.sports_booking_events` were not found; no `sports_*` tables/routines were returned by the all-schema catalog search.
- Recurring bus commute extension: no `bus_commute_*` tables or routines were returned by the all-schema catalog search. This does not mean every existing bus trip/seat feature is absent; it means this specific recurring-commute object family was not found.
- Atomic food checkout: `public.create_food_order_atomic_v2` is absent.
- Restaurant partner three-minute SLA: `turn_started_at` and `response_deadline_at` are absent from `public.restaurant_external_delivery_dispatch`; `private.refresh_restaurant_delivery_partner_sla` and `public.list_external_delivery_partner_requests_sla` are absent.

## Release implications
1. Do not apply all unmatched migrations as a batch.
2. For every candidate, recover the original SQL and map each table, column, function signature, trigger, policy, grant, and backfill against production. Classify each as present-equivalent, partially present, absent, or unresolved.
3. The add-on lifecycle, sports booking, recurring bus commute, atomic checkout, and restaurant SLA are distinct release candidates. They require dependency review and isolated replay before any production approval.
4. Keep customer atomic checkout disabled until its approved forward migration is applied and verified. The promotion branch currently intentionally keeps `ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false`.

## Current conclusion
The production commercial tenant foundation is present. Several newer capabilities are not present by their expected object names. The 416-vs-226 migration-history discrepancy remains a reconciliation task, not authorization to run migrations. Production remains unchanged.


## High-confidence filename-alias candidates (not yet content-equivalence proof)
A normalized-name comparison found several strong candidate pairs between hosted history and repository files. These should be verified by comparing full SQL bodies before recording them as equivalent:
| Hosted version | Hosted migration name | Candidate repository file |
|---|---|---|
| 20261202235730 | 20261203060000_secure_delivery_pickup_status_and_dispatch_guard | 20261203060000_secure_delivery_pickup_status_and_dispatch_guard.sql |
| 20261213170030 | 20261213180000_notify_requesters_and_agents_of_support_replies | 20261213180000_notify_requesters_and_agents_of_support_replies.sql |
| 20261213170113 | 20261213180500_count_closed_cases_in_support_resolution_metrics | 20261213180500_count_closed_cases_in_support_resolution_metrics.sql |
| 20261213171451 | 20261213183300_allow_couriers_to_link_assigned_deliveries_to_support | 20261213183300_allow_couriers_to_link_assigned_deliveries_to_support.sql |
| 20261213150924 | 20261213150700_move_courier_shift_review_to_private | 20261213150700_move_courier_shift_review_to_private.sql |
| 20261213151352 | 20261213150800_move_courier_shift_list_to_private | 20261213150800_move_courier_shift_list_to_private.sql |
| 20261213151504 | 20261213150900_fix_restaurant_delivery_partner_handoff | 20261213150900_fix_restaurant_delivery_partner_handoff.sql |
| 20261213151524 | 20261213151000_secure_restaurant_food_delivery_request | 20261213151000_secure_restaurant_food_delivery_request.sql |
| 20261213164259 | 20261213170000_unified_support_ticketing_and_assignment | 20261213170000_unified_support_ticketing_and_assignment.sql |
| 20261213170422 | 20261213181500_fix_support_escalation_recipient_loop | 20261213181500_fix_support_escalation_recipient_loop.sql |
| 20261213171220 | 20261213183000_link_support_cases_to_authorized_orders | 20261213183000_link_support_cases_to_authorized_orders.sql |
| 20261213171357 | 20261213183200_show_linked_order_in_support_console | 20261213183200_show_linked_order_in_support_console.sql |
| 20261127174113 | authenticated_public_business_directory | 20261127191500_authenticated_business_directory.sql (name differs; content comparison required) |

The pairs above explain some apparent gaps, but do not close the entire 416-to-226 reconciliation. Similarity ranking is a discovery aid only; it must never be used to decide that a migration is safe to skip or apply.


## SQL-body comparison against hosted migration records — completed sample (13 aliases)
The hosted `supabase_migrations.schema_migrations` table exposes the recorded `statements` array. A direct SQL-body comparison was therefore performed for 13 high-confidence filename-alias candidates; this is stronger than comparing names alone.

Results:
- **8 exact after comment/whitespace normalization**: hosted versions `20261202235730`, `20261213170113`, `20261213171451`, `20261213150924`, `20261213151352`, `20261213151524`, `20261213170422`, and `20261127174113`.
- **2 formatting-only differences**: hosted versions `20261213171220` and `20261213171357`. The inspected differences were whitespace around SQL tokens/commas, not logic changes.
- **2 materially different SQL bodies**: hosted versions `20261213170030` (support-reply notification patch) and `20261213164259` (unified support ticketing/assignment). Do not mark these as equivalent based on filenames.
- **1 missing/incomplete repository source**: hosted version `20261213151504` contains 4,972 characters of SQL, while the corresponding promotion-branch file `20261213150900_fix_restaurant_delivery_partner_handoff.sql` contains only comments and no executable SQL.

## Recovered historical SQL archives
To preserve the exact hosted originals without accidentally replaying them under altered version numbers, three files were archived outside `supabase/migrations/`:
- `supabase/recovered-migrations/20261213151504_fix_restaurant_delivery_partner_handoff.sql`
- `supabase/recovered-migrations/20261213170030_notify_requesters_and_agents_of_support_replies.sql`
- `supabase/recovered-migrations/20261213164259_unified_support_ticketing_and_assignment.sql`

These are recovery evidence only, not active migrations. They were not copied into the replay directory and have not been applied to production. The differing support migrations still require a statement-by-statement reconciliation to determine whether later repository files intentionally supersede or extend the hosted versions.
