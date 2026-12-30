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
