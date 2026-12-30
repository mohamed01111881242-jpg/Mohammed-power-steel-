# Maaref operational modules audit — 2026-12-30

## Scope and evidence
Static review of the repository's current `main` branch only. No production database, Supabase secrets, real customer data, Meta account, or live device was accessed. This document is an evidence-based code/configuration review, not a production-readiness certificate.

## Qafla
- `qafla.html` and `docs/QAFLA_SETUP.md` describe a tenant workspace with customers, products, stock, orders, leads, follow-ups, inbox, AI drafts/approval queue, and Meta channel setup.
- The setup guide explicitly requires Meta access tokens and app secrets to be stored in Supabase Edge Function Secrets, not in the page or repository.
- The guide says human approval is the default; AI-generated drafts are not sent until an employee reviews and sends them. Sensitive price/discount/booking/payment/refund/contract decisions are routed for approval.
- WhatsApp text sends are limited to the 24-hour service window; templates are required outside it. Channel connection must not be declared until a real test webhook arrives.
- The guide explicitly states real Meta/OpenAI connectivity depends on external secrets and verification, and that electronic payments are not part of this release.
- The current Qafla UI creates a CRM `tenants` row directly from the browser with the authenticated user's `created_by` value, then upserts AI settings. This is distinct from a platform company/application account, but the direct insert must be checked against tenant RLS and the admin-approval boundary. Do not assume the current UI is sufficient for platform-issued company/application activation.

## Bus
- Migration `20261206004829_maaref_bus_seat_booking_live_tracking.sql` creates `bus_trips` with statuses `open/full/completed/cancelled`, `opened_at`, and `ended_at`; start-trip is an authenticated RPC and direct browser table writes are revoked in later hardening migrations.
- The reviewed migration defines `bus_end_trip(p_trip_id)` as an explicit driver/admin action and checks pending confirmed bookings, then sets `completed/ended_at`. It contains no 90-minute age guard. The reviewed `bus.html` calls this RPC from the driver's End Trip button; no automatic 90-minute server-side close path was found in the reviewed migration inventory. The operating requirement is to close a trip 90 minutes after its start; implement it only as a reviewed server-side scheduled worker/RPC with idempotency and tests, not a browser timer.
- Recurring commute requests/allocations are additive foundations in migrations dated 2026-12-16. The foundation comments explicitly say it is not applied to the connected production database and that writes are exposed only through reviewed RPCs. Do not treat recurring commute as live production functionality without migration adoption and runtime tests.
- Bus security hardening revokes direct table mutations from browser roles and uses authenticated RPCs. Keep this boundary.

## Restaurants and food orders
- Repository contains restaurant menu, add-on/price-option, food-order snapshots, targeted restaurant, delivery handoff, and customer tracking migrations.
- `save_food_order_handoff` validates authenticated identity, targeted restaurant, contact/address/city and coordinate ranges before storing delivery handoff details.
- Partner dispatch includes priority sequencing, a three-minute response SLA, and serialization on the parent request row. These are database-side code paths, but the existence of migrations does not prove they are applied to production or that the complete customer-to-restaurant-to-courier journey passes end-to-end.
- The customer checkout page currently hard-codes `ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false`, disables the confirmation button, and displays a fail-closed message that no order is created or saved. This is an intentional safety gate: the customer food-order checkout is not currently open for live submission from this page.
- The migration `20261226010000_restaurant_delivery_partner_three_minute_sla.sql` is explicitly labeled development-branch only. Production adoption must be confirmed before claiming this SLA is active.

## Subscriptions and payments
- `docs/subscriptions.md` specifies 30-day initial trial, free-tier fallback, paid 30-day periods, seven-day grace period, and manual renewal by default.
- It explicitly says payment-provider selection, secure payment-intent/webhook Edge Functions, reminders, and database-level usage enforcement remain unimplemented. Therefore no real paid subscription, payment collection, or renewal should be represented as active.
- Platform/company/app creation and activation must remain subject to Maaref admin review; a client-side selection or payment-success screen must not activate a tenant without server-verified payment and admin approval.

## Notifications
- `docs/NOTIFICATIONS_SETUP.md` documents per-device Push subscriptions and a queue/dispatcher, but requires VAPID secrets and a scheduled dispatcher setup. It explicitly says background Push and WhatsApp delivery are not confirmed until secrets, scheduler, Meta template approval, and real device/number tests are completed.
- `maaref-notification-dispatcher` checks a service-role bearer or shared dispatch secret for dispatch, checks per-user Push/WhatsApp preferences and WhatsApp consent, and removes Push endpoints returning 404/410.
- No secrets were read or changed, and no messages were sent.

## Delivery and routing
- The existing route quote function is not a production-priced route guarantee while it relies on the public OSRM demo endpoint. Keep live customer pricing disabled or explicitly provisional until a contracted/self-hosted routing service with an SLA is configured and tested.
- Delivery handoff, private details and GPS checks have dedicated migrations. Any change to their RLS/RPC behavior needs isolated database tests and a security review.

## Release gates
1. Confirm migration adoption on a non-production Supabase environment, then run the existing SQL and shell regression suites for restaurant dispatch/atomic food order, bus RPCs, tenant isolation, and notifications.
2. Add/verify a server-side 90-minute bus trip closure worker and test boundary conditions, duplicate runs, and already-ended trips before enabling it.
3. Complete a test journey using separate customer, restaurant/provider, courier, and admin accounts; verify order state transitions and private handoff visibility.
4. Configure VAPID/Meta secrets and scheduler outside Git; test Push on Android and WhatsApp only with explicit consent and an approved template.
5. Select a payment provider and implement server-verified webhooks before recording any paid subscription.
6. Review Qafla tenant creation RPC/RLS against admin approval policy; preserve tenant isolation and staff roles.

## Non-actions
No migration was applied, no production settings or secrets were changed, no real notifications/payments/orders were initiated, and no existing pull request was merged.


## Additional source-level verification

### Existing isolated checkout test pipeline
- `.github/workflows/food-order-atomic-v2-isolated-check.yml` provisions a disposable PostgreSQL 17 service and runs the static client guard, fixture, trigger-closure setup, proposal migration, authenticated regression suite, anonymous-denial script, RLS boundary test, and concurrent idempotency script.
- The workflow is scoped to explicit checkout proposal/test/client paths and selected branches. Its presence proves a test pipeline is defined; it does not prove that a run passed for the current commit. No live workflow run was verified during this review.
- The tests cover forged client prices, license/pilot gates, expired license, development-only product denial, idempotent retries, notification/timeline trigger side effects, quota enforcement, pause behavior, rollback after late handoff failure, anonymous execute denial, direct private-handoff access denial, and concurrent same-key retries.
- The static checkout guard and SQL tests remain intentionally compatible with `ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false`. Keep the page closed until the pipeline passes on the intended candidate and the schema/RPC is separately approved for the target environment.

### Bus 90-minute closure: safe implementation boundary
- `bus_trips.opened_at` is the authoritative trip start timestamp and `bus_end_trip` currently refuses to end a trip while confirmed bookings remain.
- A naive timer calling `bus_end_trip` at 90 minutes would fail for trips with unresolved confirmed bookings; bypassing that guard could strand passengers or incorrectly close a trip. The release design must define a safe policy for outstanding bookings (e.g. notify and reconcile/mark no-show only when supported by an approved boarding workflow) before implementing auto-close.
- No scheduler/cron configuration or tested privileged worker was established by this source review. Therefore no auto-close migration or scheduler secret was added. A browser-only interval is not an acceptable substitute.
- Recommended next engineering unit: write a separate proposal for an idempotent server-side expiry worker with a dry-run/report mode, explicit booking reconciliation, bounded batch size, audit event, and a test clock; then test it against disposable PostgreSQL and a scheduled-worker staging environment.

### Qafla tenant approval boundary
- The page inserts into `public.tenants` and then upserts `public.ai_agent_settings` as the authenticated user. This review did not establish the full RLS policy/membership trigger chain for those tables, so it cannot certify who may create a tenant or whether a newly created space is always reviewed.
- Treat Qafla CRM workspaces as a separate concept from Maaref platform company/application provisioning. Before changing the flow, inspect the exact table policies and membership-creation trigger/RPC on a disposable database. Do not simply block all Qafla workspace creation or silently grant platform activation rights.


### Bus 90-minute worker acceptance matrix (proposal; not yet implemented)
The currently reviewed schema has only the statuses `open`, `full`, `completed`, and `cancelled`; bookings use `confirmed`, `boarded`, `cancelled`, and `no_show`. The worker must not invent new trip/booking states or treat `full` as ended.

| Scenario | Expected outcome |
|---|---|
| Trip age 89m59s | Not eligible; unchanged |
| Trip age exactly 90m | Eligible for reconciliation |
| Trip age greater than 90m | Eligible for reconciliation |
| Trip already completed/cancelled | No-op |
| Confirmed booking still exists | Do not close; emit an auditable blocked result and notify the authorized operations queue |
| Only boarded/cancelled/no_show bookings remain | May close only after the product owner approves that policy and the worker calls the same guarded close path |
| Worker runs twice or overlaps | One terminal transition only; second run is a no-op |
| Two workers claim same trip | Row-level lock / `SKIP LOCKED` or equivalent claim prevents double processing |
| Caller is anon/authenticated browser user | Cannot invoke privileged worker |
| Large backlog | Bounded batch, observable continuation, no unbounded table lock |

Implementation constraints:
1. Do not modify `bus_end_trip` to silently bypass its confirmed-booking guard.
2. A service worker must use a narrowly scoped server-only credential; never put service-role credentials in HTML, browser JavaScript, or a public endpoint.
3. Prefer a dry-run query/report first. It should return candidate trip IDs, age, status, unresolved confirmed booking count, and a blocked/eligible reason without mutating rows.
4. The mutation phase must lock the trip row, re-check age and status inside the transaction, re-check booking state, and update `status='completed'`, `ended_at`, and `updated_at` atomically only when safe.
5. Record an audit event for both successful closures and blocked trips. Do not fabricate a passenger no-show; no-show remains a driver/admin action under the existing booking workflow.
6. Inject a test clock or pass a controlled timestamp into a private test helper so the 89m59s / 90m / >90m boundary is deterministic.
7. Before scheduling, verify the actual scheduler product/configuration, invocation authentication, retry behavior, monitoring, and rollback path. No scheduler configuration was found in the reviewed repository tree; this is not proof that none exists in the connected Supabase account.

### Current implementation decision
No SQL migration, cron job, Edge Function, or production database change is included in this PR. The existing booking state machine makes a blind 90-minute close unsafe while confirmed bookings remain. The next safe implementation step is a dry-run report plus isolated PostgreSQL fixtures and tests; enabling automatic mutation requires an explicit approved passenger-reconciliation policy and a verified server-side scheduler.


### Qafla workspace creation — exact UI boundary verified

The Qafla page source was re-read at the current audit branch head. The following is directly visible in `qafla.html`:

- The setup form offers both `standalone` and `maaref` workspace sources.
- The Maaref-linked option is disabled when the user has no organization membership; the organization list is loaded from `public.memberships` for the signed-in user with `owner/admin` roles.
- `createTenant()` performs a browser-side insert into `public.tenants` with `name`, `source`, `maaref_organization_id`, and `created_by`.
- After that insert, the browser upserts `ai_agent_settings` and then reloads the user's active `tenant_members` memberships.
- The workspace selector itself is populated only from active `tenant_members` rows joined to active `tenants`.

**Policy boundary:** this is Qafla CRM workspace creation, not proof that a Maaref commercial company/application has been licensed, provisioned, or activated. Keep these concepts separate. The Maaref platform rule remains that a customer request for a new commercial company/application must be reviewed and activated by Maaref administration; a Qafla tenant row must not silently grant a platform company, license, app identity, or production activation.

**Unverified server-side requirements:** the UI source alone does not establish whether tenant INSERT is safely constrained by RLS, whether a trigger creates the matching owner membership atomically, whether standalone tenant creation is intentionally self-service, or whether `ai_agent_settings` upsert is restricted to the new tenant owner. Do not change these policies without the authoritative migration/policy source.

**Required isolated tests before changing this flow:**
1. A normal user may create only the exact class of Qafla CRM workspace explicitly permitted by product policy.
2. A Maaref-linked workspace requires an active owner/admin membership in the selected organization.
3. Tenant creation and owner-membership creation are atomic, or a failed membership step leaves no orphaned tenant.
4. A user cannot attach a tenant to an organization they do not own/manage.
5. Creating a Qafla tenant never creates or activates a Maaref commercial company, app, subscription, or license.
6. Tenant data and AI settings remain inaccessible across tenant boundaries.
7. The platform-admin approval workflow remains the only path for commercial company/application provisioning.

**Disposition:** source-level finding only. No UI, migration, RLS policy, trigger, production database, or user data was changed. Runtime authorization remains unverified until the exact schema/policy source is recovered and the disposable PostgreSQL suite can replay it.


### Commercial company administration UI — workflow separation checked

The current candidate `commercial-companies.html` has three distinct operational areas:

1. **Direct company creation:** the form labeled "إضافة شركة مباشرة" calls `commercial_owner_create_direct_tenant_for_email`. Its UI copy says the owner must already have a Maaref account and that creating the company does not issue a license or invoice automatically. This is a separate platform-admin action; it is not the customer self-service onboarding draft.
2. **Pre-creation onboarding request:** the onboarding form calls `commercial_owner_save_company_onboarding_draft`, and its UI disables saving when the draft RPC is unavailable. It explicitly states that saving a draft does not create a company, membership, license, branch, or public page.
3. **Review lifecycle:** the UI permits draft → submitted → reviewing, and rejection/cancellation. It does not expose an approval action. The review RPC itself rejects `approved`; final approval is reserved for a future atomic provisioning operation.

The page's browser bootstrap initially checks for an authenticated session, then loads the company directory and commercial dashboard through RPCs. The UI alone is not the authorization boundary: the server-side RPCs must continue to enforce platform-admin authorization. Do not rely on hidden panels, login state, or button visibility as access control.

**Remaining release gate:** the review migration and its SQL test have not passed a complete disposable PostgreSQL replay. The repository-wide migration preflight currently blocks before PostgreSQL startup. Therefore the review workflow is source-reviewed only, not runtime-validated or available as a proven live workflow.

**No action taken:** no company was created, no request was submitted, no license was issued, and no production data or settings were changed.
