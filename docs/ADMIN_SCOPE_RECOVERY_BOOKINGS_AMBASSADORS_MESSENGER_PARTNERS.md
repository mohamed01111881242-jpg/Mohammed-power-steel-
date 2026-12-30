# Expanded recovery inventory — Bookings, Ambassador, Maaref Messenger, Partners

Date: 2026-12-30
Branch: recovery/admin-scope-restoration-2026-12-30
Status: evidence-backed inventory; no production writes.

## 1) Bookings — must be a first-class unified admin section

### Existing evidence
The current `admin.html` main branch does not contain a dedicated first-class `bookings` page. The booking capabilities are scattered:
- Bus administration is a separate `bus-admin.html` page (SHA `669d114ab81db39f3b831c5443adb5f604430501`).
- Temporary courier booking administration is embedded inside the `couriers` page in `admin.html`.
- Medical appointment booking administration is not evidenced as an integrated live page in this main-branch snapshot. Maawedak appears as a page on a separate branch, but its actual full integration must be reviewed separately.
- City requests live in `city-admin.html`, and are not the same thing as bookings.

### Bus booking/admin functions and sources
The bus admin page contains dashboard readiness, drivers, trips, bookings, route/fare controls, driver rewards and wallet, support threads and cases. The source references found in `bus-admin.html` include:
- Read: `bus_routes`, `bus_route_stops`, `bus_route_segment_fares`, `bus_fare_rules`, `bus_trips`, `bus_bookings`.
- RPCs: `bus_admin_list_drivers`, `bus_admin_list_fare_rules`, `bus_admin_list_cases`, `admin_list_bus_support_threads`, `list_bus_support_messages`.
- Actions: `admin_check_platform_permission`, `bus_admin_set_driver_rewards_config`, `bus_admin_set_wallet_commission`, `bus_admin_record_driver_payment`, `bus_admin_upsert_fare_rule`, `bus_admin_update_case`, `bus_admin_set_driver_status`, `admin_reply_bus_support_thread`.
- Booking lifecycle RPCs observed in the database inventory: `bus_cancel_booking`, `bus_driver_respond_to_booking`, `bus_set_booking_status`.

### Temporary courier booking lifecycle
Admin page elements and sources:
- Booking list: `admin_list_temp_courier_bookings`.
- Incidents: `admin_list_temp_courier_incidents`.
- Incident decisions: `admin_resolve_temp_courier_incident`.
- Related workflow RPCs: `create_temp_courier_booking`, `apply_for_temp_courier_booking`, `list_available_temp_courier_bookings`, `list_my_temp_courier_bookings`, `list_temp_courier_booking_applications`, `respond_temp_courier_application`, `confirm_temp_courier_booking`, `cancel_temp_courier_booking`, `record_temp_courier_attendance`, `confirm_temp_courier_attendance`, `list_temp_courier_attendance`, `log_temp_courier_work_item`, `list_temp_courier_work_logs`, `request_temp_courier_extension`, `list_temp_courier_extensions`, `respond_temp_courier_extension`, `raise_temp_courier_booking_dispute`, `open_temp_courier_dispute`, `mark_temp_courier_settlement_paid`, `submit_temp_courier_review`, `trigger_temp_courier_sos`, `update_temp_courier_live_location`, `get_temp_courier_live_location`.
- Tables observed: `maaref_temp_courier_bookings`, `maaref_temp_courier_applications`, `maaref_temp_courier_attendance`, `maaref_temp_courier_events`, `maaref_temp_courier_extensions`, `maaref_temp_courier_incidents`, `maaref_temp_courier_live_locations`, `maaref_temp_courier_reviews`, `maaref_temp_courier_settlements`, `maaref_temp_courier_work_logs`.

### Booking section recovery requirements
Create one admin booking hub with separate tabs/queues:
1. All bookings overview with source filter (bus, temporary courier, medical/other when integrated).
2. Bus bookings: route, trip, seats/passengers, booking status, driver response, cancellation, case/escalation.
3. Temporary courier bookings: requester, city/area, dates, amount, applications, selected courier, attendance, work logs, extension, disputes, SOS, settlement, review.
4. Medical appointments: clinic, specialty, doctor, slot, consultation price, booking state, cancellation/reschedule, attendance, follow-up; keep medical details and prescriptions isolated in Maawedak with least-privilege access.
5. Other service bookings: only add when a real product workflow and backend source are evidenced.
6. Search, filters, export with authorization, audit trail, notifications, and role-based actions.
Do not represent a unified booking hub as live until the source adapters and authorization are implemented and tested.

## 2) سفير معارف — existing feature, requires complete mapping

### Existing page
`admin.html#ambassadors` / page id `ambassadors` exists on main. Page heading: `برنامج سفراء معارف`.

### Current evidenced controls
- Add ambassador: full name, phone, optional email, commission rate, notes. New ambassadors start pending.
- Ambassador list: review/edit status and commission rate.
- Referral list: referral code, source, referred user/organization, status and conversion details.
- Commission creation: choose qualified/converted referral, amount, earned date, notes; new commission is pending review.
- Commission approval and payout tracking with payout reference.
- Refresh data and copy referral code/link controls.
- Statuses observed: ambassador pending/active/suspended/rejected; referral clicked/registered/qualified/converted/invalid; commission pending/approved/paid.

### Data sources
- Tables: `maaref_ambassadors`, `maaref_ambassador_referrals`, `maaref_ambassador_commissions`.
- Referral registration RPC: `register_maaref_ambassador_referral`.
- Trigger routines: `private.notify_maaref_ambassador_commission`, `private.notify_maaref_ambassador_referral_progress`.
- The admin page directly reads/writes the three ambassador tables in its current script. This must be audited for server-side authorization/RLS; visual admin gating is not enough.

### Additional pages/actions required in the recovered complete section
- Ambassador onboarding and verification queue.
- Unique referral codes and referral attribution by user/organization/source.
- Funnel analytics (click → registration → qualified → converted).
- Commission rules, per-ambassador override, eligibility evidence, approval, payout batch, payment reference, reversals/disputes.
- Fraud/duplicate referral review, suspension/reinstatement, audit log, notifications, export.
These are recovery requirements, not claims that every item is already implemented.

## 3) مرسول معارف — not evidenced as a separate product/module yet

### Findings
- No `مرسول` or `messenger` text was found in the main `admin.html` source scan.
- No clearly named Maaref Messenger table or RPC was found in the database routine/table inventory scan.
- Existing courier and delivery systems are not proof of a separate product called `مرسول معارف`.
- The courier app supports multiple work sources (restaurant, delivery company, and platform assignments), but should not be relabeled as the Messenger product without a product spec and dedicated evidence.

### Recovery treatment
Create a separate product/module placeholder in the master scope registry marked `not yet found / requires source recovery`; do not create fake operational buttons or reuse unrelated courier tables. Search historical branches, commits, docs, and product specifications for the original Messenger scope before implementing.

### Required scope to recover from source
Search for: requester/customer journey, messenger/courier registration and verification, dispatch, pickup/dropoff, pricing, service areas, live location, proof of delivery, cash/settlement, wallet, support, disputes, business accounts, and permissions. These are search targets only, not confirmed current features.

## 4) شركاء معارف — existing partner concepts are distributed, no unified partner hub evidenced

### Existing evidence
- Organizations and memberships are managed in the platform admin.
- Delivery companies have a dedicated `deliveryCompanies` page and company partner operations.
- Restaurants have their own admin page and delivery-partner relationships.
- Commercial tenant and reseller records exist in schema `commercial`.
- No dedicated `شركاء معارف` / `partners` page ID was found in main admin navigation.

### Existing data and workflows
- Organizations: `organizations`, `memberships`, `organization_job_applications`, `organization_operating_hours`.
- Delivery companies: `delivery_company_applications`, `delivery_coverage_areas`, `delivery_courier_assignments`, `delivery_company_ledger`, `delivery_finance_ledger`, `delivery_fee_settlements`.
- Restaurant delivery partners: `restaurant_delivery_partners`; RPCs `list_restaurant_delivery_partners`, `save_restaurant_delivery_partner`, `remove_restaurant_delivery_partner`, `list_external_delivery_partner_requests`, `respond_external_delivery_request`, `admin_list_restaurant_delivery_partner_status`.
- Commercial tenants/resellers: `commercial.business_tenants`, `commercial.tenant_branches`, `commercial.tenant_memberships`, `commercial.resellers`, `commercial.reseller_product_grants`, `commercial.tenant_licenses`, `commercial.invoices`, `commercial.financial_ledger`, `commercial.settlement_records`, `commercial.audit_log`.

### Unified partner hub recovery requirements
- Partner directory and onboarding/application review.
- Partner types and service/product grants.
- Contract and license status, branch and staff management.
- Coverage/service areas, partner performance and service-level metrics.
- Orders/referrals/lead handoff where applicable.
- Fees, commissions, invoices, settlements, disputes, and audit.
- Partner support, communication, notifications, and access permissions.
Keep distinct partner types and their underlying domain workflows; do not collapse all organizations, delivery companies, restaurants, resellers, and affiliates into one generic table.

## 5) Additional overlooked admin surfaces confirmed from source

- Bus admin: separate `bus-admin.html`.
- City requests / city pulse: `city-admin.html`, with RPCs `city_admin_list_service_requests`, `city_admin_list_providers`, `city_admin_set_request_status`, `city_admin_match_provider`.
- Advanced support: `support.html`, with queue, agent assignment, escalation, messages, quality metrics, transfer, and departments.
- Courier portal: `courier.html`, extensive free courier, company courier, temporary courier, attendance, shifts, wallet, payout, SOS, maps, chat, notification and support features.
- Provider/company portal: `provider.html`, including delivery company administration, courier teams, contracts, incentives, payouts, coverage, pricing, external partner requests, negotiations and marketplace.
- Restaurant portal: `restaurant.html`, orders, preparation, menu, hours, pickup GPS, delivery partner selection and dispatch.
- Maawedak medical administration: separate branch evidence exists; must be reviewed and mapped into the platform without merging medical records into general partner or booking access.

## 6) Missingness register and next work

| Module | Main branch status | Recovery priority |
|---|---|---|
| Unified bookings | Scattered; no dedicated admin page | Critical |
| Bus booking admin | Separate page exists | High |
| Temporary courier bookings | Embedded in courier admin page | High |
| Medical appointments | Not evidenced as integrated live admin flow | Critical |
| سفير معارف | Existing page and tables; expand and audit | High |
| مرسول معارف | No distinct product evidence found yet | Critical discovery |
| شركاء معارف | Existing partner workflows distributed; no unified hub | High |
| City service requests | Separate admin page exists | Medium |
| Support center | Separate advanced page exists | High |
| Provider/restaurant/courier portals | Existing separate portals | High mapping |

## 7) Safety
No production data or schema was changed. No branch was merged. No page was represented as complete based on a label alone. The next recovery step is historical commit/branch/document search for Messenger and any original partner/bookings pages, then a complete action-to-RPC-to-permission map.
