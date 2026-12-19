# Maaref Launch Audit — 2026-12-19

## Scope
Static review of the current `main` branch and selected candidate branches. No production database writes, deployment changes, DNS changes, or merges were performed.

## Decisions

### Provider duplicate-offer PR #10 — do not merge yet
- The PR changes only `provider.html`.
- It hides requests for which the provider organization already has an offer and disables matching submit buttons while an offer is being prepared.
- It refreshes matches after a successful insert.
- This is a useful UI guard, but it does not make duplicate prevention atomic. Two tabs/devices or concurrent requests can still submit duplicate rows unless the database enforces uniqueness or an RPC serializes submissions.
- The reviewed offer-policy migrations validate provider membership, request status, targeting, and provider sector; no unique constraint on `(request_id, provider_organization_id)` was found in the reviewed migration files.
- Required next step: inspect existing duplicate data and product rules, then add a safe database-level guard or idempotent submission RPC on an isolated database before accepting the UI patch.

### Push-device activation branch — do not merge as-is
- The branch is 29 commits behind `main` and changes only `maaref-notifications.js`.
- It relocates the notification control into `.header .headrow`; pages without that exact header structure may not display it.
- The current `main` version has additional notification controls/behavior not present in that candidate version.
- Do not cherry-pick the branch wholesale. Extract only a proven, page-compatible improvement after checking every role page.

### Notification event coverage — already present on main
- `main` contains `20261217034452_complete_notification_event_dispatch.sql`.
- It creates the notification-delivery queue trigger, targeted restaurant-order notifications, customer notifications for confirmed/preparing/ready stages, and ambassador referral/commission notifications.
- The version on `main` includes a status allow-list for restaurant-stage notifications. The older candidate migration reviewed from the feature branch did not include that guard.
- Therefore, do not reapply the older candidate migration. Verify the deployed migration state and secrets separately before claiming background push delivery works.

## Restaurant and delivery flow — static-review findings
- Customer food-order creation is multi-step: create service request, insert order items, then save the delivery handoff through an RPC.
- The customer page explicitly warns users not to resubmit if a later step fails. This protects against duplicate requests but can leave a partially created order requiring support intervention.
- The restaurant notification trigger fires on insertion of the service request, before the client has finished inserting item rows and saving handoff details. A restaurant may receive an early alert while the order details are not yet fully persisted.
- Restaurant readiness is followed by a separate courier-task creation RPC; pickup GPS must be configured. No end-to-end live transaction was executed.
- Recommended fix for a future isolated test: make order + items + handoff atomic in one server-side RPC, and emit the restaurant notification only after the complete order is committed.

## Bus flow — static-review findings
- The current bus page uses the legacy `bus_trips` / `bus_bookings` flow, including driver accept/reject via `bus_driver_respond_to_booking`.
- Route stops and segment fares are read by the current page for route-aware booking.
- The recurring commute schema and driver allocation-response RPC exist in migrations, but the current `bus.html` page reviewed does not call the `bus_commute_*` RPCs. The recurring commute feature is therefore not confirmed as wired into the customer/driver UI.
- The bus admin page contains readiness checks and intentionally does not invent routes, stops, or prices. Actual live database counts were not queried in this audit.

## Release gates still open
1. Database-level duplicate-offer protection and concurrency test.
2. Atomic food-order creation and notification timing.
3. Restaurant → courier → customer delivery end-to-end test, including GPS handoff and background dispatch.
4. Confirm deployed notification migrations, VAPID configuration, dispatcher authorization, and a real device push test.
5. Decide whether recurring bus commutes are in launch scope; if yes, wire and test the UI and driver allocation flow.
6. Verify active routes, stops, fares, approved drivers, and actual bookings in a safe test environment.
7. Run role/RLS checks for customer, restaurant, courier, bus driver, support, and admin.

## Safety
No migrations were applied to production. No PR was merged. No production Pages, domain, DNS, or Supabase settings were changed. The release branch is intentionally isolated from main; reviewed source and migration changes may exist on it, but no merge or production deployment is performed until validation gates pass.


## Follow-up review — 2026-12-19

### Confirmed customer food-order RPC argument mismatch (fixed on this branch)
- The customer page called `save_food_order_handoff` without `p_restaurant_organization_id`.
- The deployed-in-repository function signature in `20261216170000_save_restaurant_food_order_handoff.sql` requires that argument and validates that the selected provider is the restaurant targeted by the request.
- Updated `customer.html` to pass `restaurantCartRestaurantId` as `p_restaurant_organization_id` (commit `7a6c0ed9ac2646f4427a7a43c8f91a73a9108aa5`). This is a source-level correction only; it has not been browser-tested or deployed.

### Remaining food-order integrity issue
- Food order creation still uses separate client requests: insert `service_requests`, insert `restaurant_order_items`, then call `save_food_order_handoff`.
- A failure between these steps can leave a partially-created request. The existing targeted-restaurant notification trigger fires on the initial `service_requests` insert, before items and handoff are saved.
- Do not claim atomic order creation. A reviewed server-side transaction/RPC is still needed; it must validate menu ownership/prices, selected restaurant, customer identity, item quantities/options, handoff fields, and notification timing. No database change was made for this yet.

### Recurring bus commute integration status
- The repository contains additive schema/RPC foundations for recurring commute lines, schedules, occurrences, and driver allocation responses (`20261216153000`, `20261216154500`, `20261216160000`, and related migrations).
- The current `bus.html` page still reads and operates the legacy `bus_trips` / `bus_bookings` flow and does not call the `bus_commute_*` RPCs. Therefore recurring scheduled commuting is not yet connected end-to-end to customer/driver UI.
- The recurring commute foundation requires an active line; the line creation RPC creates it as `pending`. Activation, passenger request/grouping, allocation orchestration, scheduled occurrence display, and complete customer/driver UI must be verified before this can be called launch-ready. Do not remove this feature from scope, but keep it marked incomplete.

### Verification boundary
- The duplicate-submitted-offer migration was re-read: it aborts if existing duplicate submitted rows are found, creates a partial unique index for `status = 'submitted'`, and retains rejected/withdrawn history.
- No migrations were applied to Supabase production. No PR was merged, no Pages/DNS setting changed, and no live end-to-end browser test was performed.


### Customer-side partial-failure guard (source-level only)
- Added a pre-insert validation requiring a selected restaurant and at least one cart item before creating a food-order service request.
- Moved the customer request-list refresh until after the handoff/route persistence steps complete, avoiding an early success-like refresh before handoff persistence.
- Updated the success message to tell the customer not to resubmit if the status refresh is delayed.
- Commit: `fcc978e3b96b0b732fe773260548a4191ae967d7`.
- This reduces avoidable partial requests and misleading UI feedback, but it does not make the multi-step write atomic and does not delay the database's existing insert-trigger notification. The server-side transaction/RPC remains required.


## Commercial company request portal — branch-only implementation
- Added `commercial-requests.html` and `commercial-requests.js` with company request submission, request history, scoped support queue, request claiming, owner assignment, internal/public conversation messages, private attachments, and owner grant management.
- Added migration `20261219000200_commercial_company_requests_and_scoped_support.sql` defining organization-scoped grants, company request/event/message/attachment records, RPC authorization, assignment, approval, notifications, audit records, and private Storage policies.
- Added the entry point to `workspaces.html` and the unified app navigation.
- The JavaScript file passed a V8 syntax parse check. The HTML entry points and navigation links were verified in the branch source.
- This implementation currently targets existing Maaref organizations where `account_type = 'company'`. It is not yet the separate white-label SaaS tenant/reseller workflow.
- Live Supabase schema inspection found no `commercial_*` tenant/reseller tables or `commercial_owner_*` RPCs. The existing `qafla.tenants` tables belong to the separate Qafla product and are not reused.
- The active grant UI is limited to company-request read, preparation, and approval. Restaurant/branch creation, menu editing, delivery-area management, and company staff invitation are not active until their actual tenant-aware mutation RPCs and isolation tests exist.
- No production migration was applied. No browser/E2E test, live Storage upload test, or permission test was run. The migration remains unverified against the live schema and must not be applied until the repository/live migration drift is reconciled and an isolated test database is available.


### Commercial request workflow follow-up — branch-only source review
- Corrected SQL dollar-quote delimiters in the support claim and owner-assignment functions; the migration now has balanced function delimiters in a static scan.
- Added a distinct support-claim step, owner-controlled assignment to a staff member with an active company-scoped preparation/approval grant, and an immediate grant-revocation control.
- Enforced separation of duties: a staff member assigned to prepare a request cannot perform its final approval/rejection. A different approver or platform owner must decide.
- Added a company-scoped conversation RPC, public replies, internal-only support notes, and permission-aware reply/attachment controls. Internal notes are not returned to company members.
- Added owner-only audit-log retrieval and audit entries for company request submission, assignment, claim, status changes, replies, attachments, and support-grant changes. Message bodies are not copied into the platform audit log.
- Added attachment upload/retry controls and a private Storage bucket with path-scoped upload/read policies.
- Read-only Supabase schema inspection confirmed the referenced base objects and helper functions exist (platform_admin_staff, platform_admins, platform_admin_audit_log, organizations, profiles, private.is_platform_admin(), private.has_org_role(uuid,text[]), and private.queue_maaref_notification(uuid,text,text,text,text,text,jsonb)). The new commercial request tables are absent from production, confirming the migration has not been applied.
- JavaScript syntax was rechecked after the latest UI changes. SQL has only been statically reviewed; no isolated Supabase branch was created because it may incur compute charges, and no production migration was run.
- The audit panel is source-complete but not browser-tested. Storage upload/download, RLS isolation across two companies, support expiry/revocation, and owner/staff separation-of-duties still require an isolated database and authenticated test accounts.
- Current branch comparison: release/maaref-launch-2026-12-19 remains an isolated branch with no commits behind main at the time of the latest compare. Do not merge based on this count alone.
- Scope reminder: this portal applies only to existing Maaref marketplace organizations with account_type = company. It does not yet provision white-label direct tenants or reseller tenants. Those require a separate tenant/reseller data model and cannot be considered ready from this work.

- A final read-only policy check found that the existing platform audit table has RLS enabled and no direct authenticated SELECT policy; the new owner audit RPC is SECURITY DEFINER and checks platform-owner identity before returning records. Authenticated clients do not receive direct table access to the audit rows.


### Atomic food-order creation — branch-only implementation
- Added migration 20261219000300_atomic_food_order_creation.sql with a SECURITY DEFINER transaction RPC that creates the food-order request, validates and snapshots each menu line, persists handoff details, and returns the request ID. Any validation or insert failure rolls back the request, items, handoff, linked delivery trigger effects, and queued notifications together.
- The RPC checks the authenticated customer membership and customer organization, the delivery-orders feature gate, listed restaurant ownership, current menu availability, selected variant and add-on names, server-side prices, quantities, add-on limits, recipient/contact fields, city, and map coordinate bounds. It does not trust client-supplied item names or prices.
- Added a submission-key table and transaction advisory lock so retries with the same key return the original request instead of creating a duplicate after a lost network response.
- Updated customer.html to use the atomic RPC for food orders only. The regular parcel-delivery flow remains on its existing path. The customer keeps the same submission key for an unchanged retry and rotates it when the order payload changes.
- Static checks passed: customer JavaScript parses, the food-order direct item insert and separate handoff call are no longer used in that path, and the parcel-delivery handoff path remains present.
- Production read-only schema inspection confirmed the referenced tables, columns, constraints, feature-gate function, membership helper, and existing handoff RPC are present. This is schema compatibility evidence, not an execution test of the new migration.
- The linked-delivery creation and restaurant notification triggers remain intact. Because the new RPC performs all writes in one database transaction, trigger-created delivery rows and notification queue records are not committed/visible to workers until the full order and handoff have succeeded.
- No migration was applied to production. No isolated database branch was created, and no live browser/E2E test was performed. The SQL still requires execution on an isolated Supabase database plus tests for valid/invalid variants, add-ons, pricing changes, concurrency/idempotent retries, RLS boundaries, and trigger rollback behavior.
- The final source scan confirms all seven inline scripts in customer.html and commercial-requests.js pass JavaScript syntax parsing; the atomic food-order SQL has one balanced function body and no malformed dollar-quote lines. This remains static validation only, not a database execution test.


### Recurring bus commute — repository vs production boundary
- The repository contains four additive recurring-commute migrations: the schema foundation, driver line/schedule RPCs, driver allocation response, and group passenger requests/offers.
- The connected production migration history currently ends at 20261217034452; none of the recurring-commute migrations are applied there.
- bus.html contains no bus_commute_* calls. The current customer/driver interface remains on the legacy bus_trips / bus_bookings flow.
- The commute foundation is not yet operational end-to-end: line activation/admin controls, driver discovery of matching group requests, occurrence-to-live-trip linkage, and customer/driver UI wiring still need to be designed and tested. Keep this feature in scope, but do not advertise recurring scheduled commutes as available.


## Commercial on-demand delivery product — approved scope recorded
- Owner approved a standalone, white-label on-demand delivery and open-request marketplace inspired by the broad service model of apps such as Mrsool, without copying its brand or protected assets.
- Added `docs/COMMERCIAL_ON_DEMAND_DELIVERY_PRODUCT_SPEC.md` on the isolated release branch. It defines customer, courier, merchant, company admin, support, platform owner and reseller surfaces; open-ended shopping, restaurant orders, point-to-point parcels, courier offers, tracking, scheduling, group orders, proof of handoff, subscriptions, transparent pricing, dispute handling, tenant isolation, and release acceptance gates.
- Product is intended for direct-company and reseller rental and possible standalone sale. Per-company branding/domain and tenant-scoped data are required. Cash/direct collection is supported initially; online payments remain a later optional phase.
- This commit is requirements/documentation only. No app pages, runtime services, tenant schema, migrations, Supabase changes, production deployment, domain/DNS changes, or merge to `main` were performed. The product must remain separate from Maaref core and must not delay the current Maaref restaurant/delivery/bus launch.


## Commercial tenant foundation — branch-only schema draft
- Added `supabase/migrations/20261219000400_commercial_tenant_foundation.sql` as an additive schema draft on the isolated release branch.
- Defines 10 separate commercial tables: tenants, reseller assignments, tenant memberships, branding, domains, plans, plan features, subscriptions, per-tenant feature overrides, and tenant audit log.
- Reseller collection method and commission are stored per reseller-client assignment. A client can have only one current/pending/paused reseller assignment, while historical ended assignments remain available and reassignment is possible.
- Tenant domains require verification before becoming primary. Tenant branding is stored independently. Subscription and feature entitlements are represented separately so plans can be overridden with an audited reason and optional expiry.
- All ten tables have RLS enabled and direct anon/authenticated table privileges revoked. No client RPCs or direct policies are opened in this foundation migration; later migrations must add narrow authorization-checked server functions and test them.
- Static source checks: 10 table declarations; RLS/revoke loop present; no direct table grants; dollar-quote delimiters balanced; partial unique index enforces one current reseller assignment. This is not a PostgreSQL parse or execution test.
- Important remaining gates: verify existing production object-name collisions using read-only metadata; validate SQL against an isolated PostgreSQL/Supabase database; add and test owner-only tenant creation, reseller assignment, membership invitation/revocation, domain verification, branding updates, subscription/feature evaluation and audit RPCs; add negative cross-tenant RLS tests.
- No migration was applied to production. No app pages, production data, DNS, Pages, or main branch were changed.
