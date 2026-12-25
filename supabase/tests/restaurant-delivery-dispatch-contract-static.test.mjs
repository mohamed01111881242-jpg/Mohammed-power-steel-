import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const coverageRouting = readFileSync(
  'supabase/migrations/20261212165342_route_restaurant_delivery_by_company_coverage.sql',
  'utf8'
);
const providerDashboard = readFileSync('provider.html', 'utf8');

const partnerFirstDispatch = readFileSync(
  'supabase/migrations/20261214145948_restaurant_delivery_partner_first_dispatch_v2.sql',
  'utf8'
);
const partnerRejectFallback = readFileSync(
  'supabase/migrations/20261214150001_restaurant_partner_reject_fallback_dispatch_v1.sql',
  'utf8'
);
const coverageStatus = readFileSync(
  'supabase/migrations/20261214150232_restaurant_partner_coverage_state_precision_v1.sql',
  'utf8'
);
const deliveryHandoff = readFileSync(
  'supabase/migrations/20261213155922_keep_customer_dropoff_details_private_for_restaurants.sql',
  'utf8'
);

// Company routing must match the pickup city, and intercity trips must also
// match the destination city before a partner dispatch row is created.
assert.match(coverageRouting, /after insert on public\.delivery_route_details/i);
assert.match(coverageRouting, /pickup_area\.is_active[\s\S]*?lower\(trim\(pickup_area\.city\)\) = lower\(trim\(v_request\.city\)\)/i);
assert.match(coverageRouting, /new\.trip_type <> 'intercity'[\s\S]*?dropoff_area\.is_active[\s\S]*?lower\(trim\(dropoff_area\.city\)\) = lower\(trim\(new\.dropoff_city\)\)/i);
assert.match(coverageRouting, /on conflict \(delivery_request_id, delivery_organization_id\) do nothing/i);

// Dispatch is gated on the parent food order being ready, and a still-eligible
// partner must get its response window before any free courier is offered.
assert.match(partnerFirstDispatch, /v_parent_stage is distinct from 'ready'/i);
assert.match(partnerFirstDispatch, /parent\.targeted_provider_organization_id=v_req\.organization_id/i);
assert.match(partnerFirstDispatch, /return jsonb_build_object\('state','waiting_company_partner'\)/i);
assert.match(partnerFirstDispatch, /v_trip_type<>'intercity'[\s\S]*?dest_area\.city[\s\S]*?v_dropoff_city/i);
assert.match(partnerFirstDispatch, /pr\.location_permission='granted'/i);
assert.match(partnerFirstDispatch, /pr\.last_seen_at>now\(\)-interval '3 minutes'/i);
assert.match(partnerFirstDispatch, /public\.is_platform_courier_scheduled_now\(p\.user_id\)/i);
assert.match(partnerFirstDispatch, /<2\s*$/m);
assert.match(partnerFirstDispatch, /response_seconds',45/i);
assert.match(partnerFirstDispatch, /not exists\(select 1 from public\.platform_delivery_dispatch_attempts x where x\.delivery_request_id=v_req\.id and x\.courier_user_id=p\.user_id\)/i);

// Partner rejection must re-enter the ordered dispatch function. Acceptance
// requires an unexpired company quote and cancels competing pending partners.
assert.match(partnerRejectFallback, /if not p_accept then[\s\S]*?status='rejected'[\s\S]*?private\.dispatch_ready_restaurant_food_order\(p_delivery_request_id\)/i);
assert.match(partnerRejectFallback, /quote_expires_at>now\(\)/i);
assert.match(partnerRejectFallback, /status='accepted'[\s\S]*?where id=v_dispatch\.id/i);
assert.match(partnerRejectFallback, /status='cancelled'[\s\S]*?status='pending'/i);

// Restaurant-facing status must identify partner coverage gaps without
// exposing customer handoff data through the restaurant's normal status view.
assert.match(coverageStatus, /private\.has_org_role\(v_org,array\['owner','admin','manager'\]\)/i);
assert.match(coverageStatus, /'no_coverage'/i);
assert.match(coverageStatus, /'company_partners',v_partners/i);
assert.doesNotMatch(coverageStatus, /dropoff_address|contact_phone|contact_name/i);

// Delivery handoff creation remains scoped to restaurant management and an
// accepted order for that exact restaurant; the customer's destination is
// copied only into the dedicated handoff record.
assert.match(deliveryHandoff, /private\.has_org_role\(p_restaurant_organization_id,array\['owner','admin','manager'\]\)/i);
assert.match(deliveryHandoff, /o\.provider_organization_id=p_restaurant_organization_id and o\.status='accepted'/i);
assert.match(deliveryHandoff, /insert into public\.delivery_handoff_details/i);
assert.match(deliveryHandoff, /insert into public\.delivery_route_details/i);


const deliveryCreation = readFileSync(
  'supabase/migrations/20261213155922_keep_customer_dropoff_details_private_for_restaurants.sql',
  'utf8'
);
const partnerResponse = readFileSync(
  'supabase/migrations/20261214150001_restaurant_partner_reject_fallback_dispatch_v1.sql',
  'utf8'
);

// The restaurant can create a delivery task only for an accepted food order
// belonging to the same restaurant; retries must return the existing child task.
assert.match(deliveryCreation, /private\.has_org_role\(p_restaurant_organization_id,array\['owner','admin','manager'\]\)/i);
assert.match(deliveryCreation, /r\.id=p_food_order_request_id and r\.request_type='food_order' and r\.status='in_progress'/i);
assert.match(deliveryCreation, /o\.provider_organization_id=p_restaurant_organization_id and o\.status='accepted'/i);
assert.match(deliveryCreation, /where r\.request_type='delivery' and r\.parent_request_id=v_order\.id limit 1/i);
assert.match(deliveryCreation, /if v_delivery_request_id is not null then return v_delivery_request_id/i);
assert.match(deliveryCreation, /p_pickup_accuracy_m>100/i);
assert.match(deliveryCreation, /insert into public\.delivery_handoff_details/i);
assert.match(deliveryCreation, /insert into public\.delivery_route_details/i);
assert.match(deliveryCreation, /v_handoff\.dropoff_address[\s\S]*?v_handoff\.dropoff_latitude[\s\S]*?v_handoff\.dropoff_longitude[\s\S]*?v_handoff\.dropoff_city/i);

// Partner responses are company-manager scoped. Acceptance requires a live
// quote, and rejection hands control back to the ordered dispatch procedure.
assert.match(partnerResponse, /private\.has_org_role\(p_organization_id,array\['owner','admin','manager'\]\)/i);
assert.match(partnerResponse, /where delivery_request_id=p_delivery_request_id and organization_id=p_organization_id and quote_expires_at>now\(\)/i);
assert.match(partnerResponse, /status='accepted'[\s\S]*?where id=v_dispatch\.id/i);
assert.match(partnerResponse, /private\.dispatch_ready_restaurant_food_order\(p_delivery_request_id\)/i);


const companyOptions = readFileSync(
  'supabase/migrations/20261214145223_restaurant_delivery_company_partner_options_v1.sql',
  'utf8'
);
const adminDispatch = readFileSync(
  'supabase/migrations/20261214145539_admin_restaurant_delivery_dispatch_control_v1.sql',
  'utf8'
);
const partnerMonitor = readFileSync(
  'supabase/migrations/20261214150114_admin_restaurant_delivery_partner_monitor_v1.sql',
  'utf8'
);
const partnerStatus = readFileSync(
  'supabase/migrations/20261214150021_restaurant_delivery_status_company_partner_visibility_v1.sql',
  'utf8'
);

// Company options and partner mutations remain restaurant-manager scoped,
// and only listed delivery-company accounts may be linked.
assert.match(companyOptions, /private\.has_org_role\(p_restaurant_organization_id,array\['owner','admin','manager'\]\)/i);
assert.match(companyOptions, /account_type='delivery_company' and o\.is_listed=true/i);
assert.match(companyOptions, /p_priority not between 1 and 20/i);
assert.match(companyOptions, /on conflict\(restaurant_organization_id,delivery_organization_id\) do update/i);

// Manual dispatch is platform-permission gated and leaves an immutable audit
// event containing the attempted result.
assert.match(adminDispatch, /admin_check_platform_permission\('delivery\.manage'\)/i);
assert.match(adminDispatch, /restaurant\.delivery\.manual_dispatch_attempt/i);
assert.match(adminDispatch, /insert into public\.platform_admin_audit_log/i);

// Restaurant status is role-scoped and returns company status without exposing
// customer handoff address or phone data.
assert.match(partnerStatus, /private\.has_org_role\(v_org,array\['owner','admin','manager'\]\)/i);
assert.doesNotMatch(partnerStatus, /dropoff_address|contact_phone|contact_name/i);

// Platform-wide partner monitoring remains owner-only.
assert.match(partnerMonitor, /private\.is_platform_admin\(\)/i);
assert.match(partnerMonitor, /restaurant_external_delivery_dispatch/i);

// The delivery-company inbox uses the SLA-aware RPC and displays the active timer.
assert.match(providerDashboard, /list_external_delivery_partner_requests_sla/);
assert.match(providerDashboard, /seconds_remaining/);
assert.match(providerDashboard, /المهلة المتبقية/);
assert.match(providerDashboard, /data-external-accept/);


// The countdown must use the server deadline (not a drifting local counter),
// refresh once per second, and disable both actions exactly at expiry.
assert.match(providerDashboard, /Date\.parse\(node\\.dataset\\.partnerSlaDeadline\|\|''\)/);
assert.match(providerDashboard, /Math\.ceil\(\(deadline-Date\.now\(\)\)\/1000\)/);
assert.match(providerDashboard, /card\?\.querySelectorAll\('\[data-external-accept,\[data-external-reject\]'\)\.forEach\(button=>button\.disabled=seconds===0\)/);
assert.match(providerDashboard, /setInterval\(tickPartnerSla,1000\)/);
assert.match(providerDashboard, /loadDeliveryDispatch\(\);\}\},15000\)/);

console.log('restaurant delivery routing, partner-first fallback, handoff privacy, admin audit, partner scope, and SLA countdown contracts passed');
