# Maaref admin scope recovery — inventory batch 1

Date: 2026-12-30
Base: `main`
Branch: `recovery/admin-scope-restoration-2026-12-30`

## Purpose and safety

This is a read-only recovery inventory of existing UI and database capabilities. It does not claim that the full historical 120-page / 500-action target has been recovered. It does not change production data, Supabase schema, secrets, deployment aliases, or merge any existing PR.

## Confirmed admin UI snapshots

The following existing `admin.html` files were fetched from GitHub and measured from their source:

| Ref | File size (characters) | Static button elements | Page containers (IDs) |
|---|---:|---:|---|
| `main` | 382,221 | 250 | 22 |
| `feature/maaref-admin-workspaces` | 301,144 | 202 | 18 |
| `feature/dashboard-command-tools` | 379,129 | 249 | 22 |
| `feature/maaref-mawedak-admin-section` | 383,948 | 251 | 23 |
| `feature/maaref-commercial-platform` | 396,585 | 259 | 25 |
| `feature/maaref-ai-workforce` | 274,645 | 187 | 17 |

Counts are source-level measurements, not proof that each control is wired, authorized, or operational. Dynamic controls generated in JavaScript may not be counted by the static button scan.

### Main branch page IDs observed

`home`, `advancedAnalytics`, `organizations`, `ambassadors`, `users`, `restaurants`, `deliveryCompanies`, `foodOrders`, `requests`, `offers`, `professionals`, `admin`, `couriers`, `marketPromotions`, `platformAds`, `aiOperations`, `subscriptions`, `finance`, `controlCenter`, `settings`, `notifications`, `support`.

### Additional page IDs observed on the commercial-platform branch

`technology`, `directCompanies`, `resellerCompanies`, `commercialProducts`.

### Additional page ID observed on the Maawedak branch

`mawedak`.

### Additional page ID observed on the AI workforce branch

`sectorTools`.

The branch variants are not interchangeable: some have fewer sections, while others introduce commercial administration, AI workforce, or Maawedak. They must be compared at component and RPC level before any consolidation.

## Confirmed database inventory

A live read-only metadata query against Supabase project `llkxjglbxxsrhagjfhqx` returned:

- `public`: 135 base tables.
- `commercial`: 26 base tables.
- `qafla`: 16 base tables.
- `public`: 375 routines/functions.
- `private`: 84 routines/functions.
- Other system/extension schemas also contain routines and tables; these are not all platform-owned features.

Selected business tables observed:

### Platform administration and audit
- `platform_admins`, `platform_admin_staff`, `platform_admin_audit_log`, `activity_log`, `platform_feature_controls`.

### Commercial / tenants / reseller operations
- `commercial.products`, `commercial.product_plans`, `commercial.plan_entitlements`, `commercial.license_entitlements`, `commercial.business_tenants`, `commercial.tenant_branches`, `commercial.tenant_memberships`, `commercial.resellers`, `commercial.reseller_product_grants`, `commercial.invoices`, `commercial.financial_ledger`, `commercial.collection_reports`, `commercial.settlement_records`, `commercial.audit_log`.

### Requests, marketplace, offers, and organizations
- `organizations`, `memberships`, `service_requests`, `service_request_timeline`, `offers`, `deal_agreements`, `provider_reviews`, `marketplace_products`, `marketplace_promotions`.

### Restaurants, food orders, and delivery
- `restaurant_menu_items`, `restaurant_order_items`, `restaurant_order_operations`, `restaurant_pickup_locations`, `restaurant_delivery_partners`, `restaurant_external_delivery_dispatch`, `delivery_courier_assignments`, `delivery_company_ledger`, `delivery_finance_ledger`, `delivery_fee_settlements`, `delivery_pricing_rules`, `delivery_route_details`, `delivery_route_quotes`, `delivery_handoff_proofs`.

### Couriers and field operations
- `delivery_courier_profiles`, `delivery_courier_presence`, `courier_operating_zones`, `courier_zone_groups`, `courier_zone_group_members`, `courier_shift_requests`, `courier_leave_requests`, `courier_sos_alerts`, `courier_monitoring_events`, `courier_wallet_ledger`, `courier_payout_requests`, `platform_courier_profiles`, `platform_delivery_assignments`, `platform_courier_weekly_schedules`.

### Support, notifications, and AI
- `support_cases`, `support_case_messages`, `support_case_assignment_history`, `maaref_notifications`, `maaref_notification_preferences`, `maaref_notification_jobs`, `maaref_push_subscriptions`, `ai_action_log`, `ai_action_approvals`.

### Bus and bookings
- `bus_routes`, `bus_route_stops`, `bus_route_segment_fares`, `bus_trips`, `bus_bookings`, `bus_dispatch_attempts`, `bus_waitlist`, `bus_trip_cases`, `bus_support_threads`, `bus_support_messages`.

### Commercial support and tenant controls
- `commercial.support_cases`, `commercial.support_case_messages`, `commercial.support_case_audit`, `commercial.support_staff`, `commercial.support_notifications`, `commercial.owner_access_policies`, `commercial.tenant_branding`, `commercial.tenant_licenses`.

## Recovered module map — evidence-backed, not yet complete

1. Command center and analytics.
2. Organizations, activities, branches, memberships, and professional providers.
3. Service requests, offers, negotiation, and agreements.
4. Restaurants, menus, food orders, and delivery operations.
5. Platform and company couriers, groups, zones, shifts, attendance, GPS, incidents, and wallets.
6. Bus routes, stops, trips, bookings, dispatch, waitlists, and cases.
7. Subscriptions, plans, products, licensing, resellers, tenant branches, and commercial settlements.
8. Marketplace promotions and platform advertising.
9. Support queues, cases, messages, assignments, and notifications.
10. Platform staff, roles/permissions, feature controls, audit logs, and system settings.
11. AI actions, approvals, workforce/automation operations.
12. Maawedak health-service administration (present as a dedicated page on a discovered branch; exact full feature scope still to be mapped).

## Required next recovery passes

1. Fetch and compare complete admin page markup and JavaScript across the richest branch variants; map every page to its data source, RPC, and permission check.
2. Inventory all HTML/JS app entry points and route links (customer, provider, restaurant, courier, bus, support, admin).
3. Inventory public RPC signatures and Edge Functions, then map each UI action to its actual backend operation.
4. Audit admin staff roles and permission enforcement; distinguish visual hiding from server-side authorization.
5. Build a page/action registry with statuses: wired, partially wired, UI-only, blocked, duplicate, deprecated.
6. Only after this evidence pass, design a consolidated admin navigation and recover missing screens. Do not fabricate controls or label placeholders as live.

## Explicit non-goals in this batch

- No production migration or SQL write.
- No PR merge or retargeting.
- No changes to `main` application files.
- No deployment or preview publication.
- No claim that the target 120 pages / 500+ actions is complete.
