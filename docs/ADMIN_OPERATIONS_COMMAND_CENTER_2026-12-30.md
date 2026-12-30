# Operations Command Center — implementation and acceptance record
Date: 2026-12-30
Branch: `recovery/admin-scope-restoration-2026-12-30`

## Delivered preview
File: `apps/admin-operations/index.html`
Commit: `b8a0645d9ed6629286ef38ae73e5856e1ed06d3a`
A separate read-only Arabic RTL operations console was added. It contains:
- Delivery operations
- Restaurant food-order operations
- City/service requests
- Search and status filtering
- Counts and manual refresh
- Login followed by a protected RPC permission check
- No direct table reads, no write controls, no payment actions, and no exact GPS coordinate display

## Verified database contracts

### Delivery
RPC: `public.admin_list_delivery_operations()`
- SECURITY DEFINER, empty search_path
- Requires authenticated session and `public.admin_check_platform_permission('delivery.read')`
- Returns at most 300 delivery requests from the last 90 days, prioritized for open/in-progress and urgent items
- Fields consumed by UI: request_id, request_title, request_city, request_status, delivery_priority, created_at, updated_at, delivery_fee_egp, company_name, courier_name, courier_email, courier_lane, assignment_status, assignment_id, attempt_expires_at, road_distance_km, quoted_delivery_fee_egp
- UI intentionally does not show raw pickup/dropoff coordinates or personal address fields.

### Restaurant orders
RPC: `public.admin_list_food_order_operations()`
- SECURITY DEFINER, empty search_path
- Requires `auth.uid()` and `private.is_platform_admin()`
- Returns up to 200 restaurant food orders with restaurant stage, item total, related delivery request, assignment and courier summary
- Fields consumed by UI: request_id, request_title, request_status, restaurant_stage, restaurant_name, restaurant_city, created_at, food_total, delivery_request_id, delivery_status, courier_name, courier_status
- This currently has a stricter platform-admin gate than the delivery list. Staff with delivery.read may therefore see delivery but be denied food-order data; this is retained rather than broadening access without an agreed permission policy.

### City/service requests
RPC: `public.city_admin_list_service_requests(text)`
- SECURITY DEFINER, empty search_path
- Requires `public.admin_check_platform_permission('city.read')`
- Returns at most 500 service requests, optionally filtered by status
- Fields consumed: id, customer_id, customer_name, customer_phone, city, district, category, title, details, contact_phone, needed_by, status, admin_note, created_at, matched_organization_id
- UI currently displays only operational contact and request fields, not internal customer IDs.

## Safety and known limitations
- The preview is read-only. No status transitions, courier assignments, dispatch, cancellation, payout, settlement, or notification sends were added.
- No live data fetch with a real owner/staff JWT was possible in this work session. Login, RPC permission behavior, returned JSON types, and row rendering still require browser tests.
- The food-order RPC is owner-only while the other two use scoped permissions. Do not weaken this guard just to make all tabs load.
- If a tab fails, the UI reports the RPC error and keeps the other tabs available.
- The UI uses a Supabase publishable key only; no service-role or secret key is embedded.
- No database writes, schema changes, migrations, or production alias changes were performed.

## Acceptance tests still required
1. Platform owner logs in; all three tabs load and display real records.
2. Staff with `delivery.read` but without `city.read` can see delivery only; city tab returns an authorization error.
3. Staff without `delivery.read` is denied delivery RPC.
4. Non-admin is denied food-order RPC.
5. Unauthenticated session cannot see workspace.
6. Search and status filters do not change source data.
7. Confirm that all fields are rendered safely as text and no raw coordinates/addresses appear in list output.
8. Verify empty results and individual RPC failures on mobile.
9. Only after isolated tests, design explicit write workflows and approval controls. No operational mutation should be exposed from this read-only preview.

## Production status
Preview only. Not merged to main. Not promoted to production. No live dispatch, delivery, payout, or settlement operation was triggered.
