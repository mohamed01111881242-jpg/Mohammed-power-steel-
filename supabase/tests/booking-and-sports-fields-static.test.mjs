import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const bus = readFileSync('bus.html', 'utf8');
const busAdmin = readFileSync('bus-admin.html', 'utf8');
const commutePage = readFileSync('bus-commute.html', 'utf8');
const spec = readFileSync('docs/BOOKINGS_AND_SPORTS_FIELDS_FOUNDATION.md', 'utf8');
const sportsSql = readFileSync('supabase/migrations/20261226130000_sports_facility_booking_core.sql', 'utf8');
const commuteRecoverySql = readFileSync('supabase/migrations/20261226150000_bus_commute_allocation_recovery.sql', 'utf8');
const commuteAdminSql = readFileSync('supabase/migrations/20261226170000_bus_commute_admin_controls.sql', 'utf8');
const commuteRequesterSql = readFileSync('supabase/migrations/20261226180000_bus_commute_requester_tracking.sql', 'utf8');
const commuteSameDateSql = readFileSync('supabase/migrations/20261226190000_bus_commute_same_date_passenger_guard.sql', 'utf8');
const commuteManagementSql = readFileSync('supabase/migrations/20261226200000_bus_commute_requester_management.sql', 'utf8');
const commuteSmoke = readFileSync('supabase/tests/bus-commute-postgres-smoke.sql', 'utf8');
const sportsApi = readFileSync('docs/SPORTS_BOOKING_API.md', 'utf8');
const sportsSmoke = readFileSync('supabase/tests/sports-booking-postgres-smoke.sql', 'utf8');
const sportsNotifications = readFileSync('supabase/migrations/20261226140000_sports_booking_notifications.sql', 'utf8');
const sportsNotificationsSmoke = readFileSync('supabase/tests/sports-booking-notifications-smoke.sql', 'utf8');
const sportsConcurrency = readFileSync('supabase/tests/sports-booking-concurrency.sh', 'utf8');
const sportsCustomer = readFileSync('sports.html', 'utf8');
const sportsOwner = readFileSync('sports-owner.html', 'utf8');

// Existing bus booking must remain server-authoritative and visibly distinguish
// a request awaiting driver approval from a confirmed/boarded booking.
for (const rpc of ['bus_book_seats', 'bus_join_waitlist', 'bus_cancel_booking', 'bus_cancel_waitlist']) {
  assert.ok(bus.includes(rpc), 'Missing bus booking RPC: ' + rpc);
}
for (const state of ['pending_driver', 'dispatch_failed', 'confirmed', 'boarded']) {
  assert.ok(bus.includes(state), 'Missing explicit booking state: ' + state);
}
assert.match(bus, /bus_book_seats'[\s\S]{0,1000}?p_seats_count:seats/);
assert.match(bus, /getSelectedSegmentFare\(\)/);
assert.match(bus, /const subtotal=fare\*seats,fee=Number\(t\.booking_fee\|\|0\)/);
assert.match(bus, /لا يتأكد الحجز إلا بعد قبول السائق/);
assert.match(bus, /لا يوجد سعر معتمد لهذا الجزء من الخط حتى الآن/);
assert.match(busAdmin, /from\('bus_bookings'\)/);
assert.match(busAdmin, /busBookingCount|bookingCount/);
assert.match(bus, /<link rel="manifest" href="\.\/maaref\.webmanifest">/, 'Bus booking page must expose the Maaref PWA manifest');
assert.match(busAdmin, /<link rel="manifest" href="\.\/maaref\.webmanifest">/, 'Bus admin page must expose the Maaref PWA manifest');

// Sports facilities are deliberately a separate timed-resource product.
// These assertions keep the implementation spec explicit about safety gates.
for (const required of [
  'sports_facilities', 'sports_courts', 'sports_court_hours',
  'sports_court_pricing', 'sports_court_blackouts', 'sports_bookings',
  'sports_booking_events', 'PostgreSQL', 'RLS', 'Africa/Cairo',
  'طلبان متزامنان', 'الطلب المعلق يظل حاجزًا لها', 'لا نضيف بوابة دفع'
]) {
  assert.ok(spec.includes(required), 'Missing sports booking requirement: ' + required);
}

// Sports database foundation must enforce time overlap, owner approval, server pricing,
// audit history, and RPC-only booking mutations. These are static checks, not SQL execution.
for (const table of [
  'sports_facilities', 'sports_courts', 'sports_court_hours',
  'sports_court_pricing', 'sports_court_blackouts', 'sports_bookings',
  'sports_booking_events'
]) {
  assert.ok(sportsSql.includes('create table if not exists public.' + table + ' ('), 'Missing sports table: ' + table);
}
for (const required of [
  "exclude using gist (court_id with =, tstzrange(starts_at,ends_at,'[)') with &&)",
  "where (status in ('requested','confirmed'))",
  'Only platform administrators can approve facilities',
  'new.owner_user_id is distinct from old.owner_user_id',
  "p_starts_at at time zone 'Africa/Cairo'",
  'grant select,insert,update,delete on public.sports_court_blackouts to authenticated',
  'sports_log_booking_event',
  'sports_admin_list_facilities',
  'sports_is_platform_admin',
  'using (public.sports_is_platform_admin())',
  'grant execute on function public.sports_admin_list_facilities() to authenticated',
  'sports_court_pricing_no_same_duration_overlap',
  'where (is_active);',
  'check (is_closed or closes_at > opens_at)',
  "tsrange(timestamp '2000-01-01' + (starts_at - time '00:00'),timestamp '2000-01-01' + (ends_at - time '00:00'),'[)') with &&",
  'sports_guard_blackout_actor',
  'A future booking cannot be completed',
  'A booking cannot be confirmed after its start time',
  'v_starts_at<=now()',
  'sports_get_court_availability',
  'generate_series(',
  'sports_create_booking',
  'Booking must start on a 30-minute boundary',
  "date_trunc('hour',(p_date+greatest(h.opens_at,p.starts_at))::timestamp)",
  "make_interval(mins=>ceil(extract(minute from (p_date+greatest(h.opens_at,p.starts_at))::timestamp)/30.0)::integer*30)",
  "interval '30 minutes'",
  'sports_owner_update_booking',
  'sports_customer_cancel_booking',
  'create policy sports_facilities_admin_read',
  'create policy sports_bookings_no_direct_access',
  'create policy sports_events_no_direct_access',
  'revoke all on public.sports_bookings,public.sports_booking_events from anon,authenticated',
  'grant execute on function public.sports_get_court_availability(uuid,date) to anon,authenticated',
  'grant execute on function public.sports_create_booking(uuid,timestamptz,timestamptz,text) to authenticated'
]) {
  assert.ok(sportsSql.includes(required), 'Missing sports database safeguard: ' + required);
}
assert.ok(!sportsSql.split('\n').some(line => ['as $', '$;', 'end $;'].includes(line.trim())), 'Every SQL function must use a matching dollar-quote terminator');
assert.ok(!sportsSql.includes('create policy sports_bookings_public_read'), 'Bookings must not have public read access');
assert.ok(!sportsSql.includes('grant select on public.sports_bookings to anon'), 'Bookings must not be granted to anon');
 
// Keep SECURITY DEFINER routines hardened against search_path hijacking, and
// preserve the facility approval guard on both INSERT and UPDATE paths.
const securityDefinerBlocks = [...sportsSql.matchAll(/create (?:or replace )?function[\s\S]*?\$\$;/gi)]
  .map(match => match[0])
  .filter(block => /security definer/i.test(block));
assert.ok(securityDefinerBlocks.length >= 5, 'Expected the protected sports SECURITY DEFINER routines');
for (const block of securityDefinerBlocks) {
  assert.match(block, /security definer[\s\S]{0,80}set search_path=''/i,
    'Every sports SECURITY DEFINER routine must pin an empty search_path');
}
assert.match(sportsSql, /if tg_op='INSERT' then[\s\S]{0,220}new\.is_approved[\s\S]{0,220}Only platform administrators can approve facilities/i,
  'Facility approval must be guarded on INSERT, not only UPDATE');
assert.match(sportsSql, /new\.owner_user_id is distinct from auth\.uid\(\)/,
  'A facility INSERT must bind its owner to the signed-in user unless an admin creates it');
for (const signature of [
  'sports_admin_set_facility_approval(uuid,boolean)',
  'sports_admin_list_facilities()',
  'sports_create_booking(uuid,timestamptz,timestamptz,text)',
  'sports_get_court_availability(uuid,date)',
  'sports_list_my_bookings()',
  'sports_owner_update_booking(uuid,text,text)',
  'sports_customer_cancel_booking(uuid,text)'
]) {
  assert.ok(sportsSql.includes('revoke all on function public.' + signature + ' from public,anon,authenticated'),
    'Sports RPC must revoke default execute grants: ' + signature);
}


for (const contract of [
  'sports_get_court_availability',
  'sports_create_booking',
  'sports_list_my_bookings',
  'sports_owner_update_booking',
  'sports_customer_cancel_booking',
  'sports_admin_set_facility_approval',
  'sports_admin_list_facilities',
  'Pending requests do not expire automatically'
]) {
  assert.ok(sportsApi.includes(contract), 'Missing sports API contract: ' + contract);
}

assert.ok(!sportsSmoke.split('\n').some(line => ['do $','end $;'].includes(line.trim())), 'PostgreSQL smoke blocks must use matching dollar-quote delimiters');

for (const scenario of [
  'Self-approval unexpectedly succeeded',
  'Cross-customer booking read unexpectedly succeeded',
  'Direct booking table read unexpectedly succeeded',
  'Facility owner could not list their own booking',
  'Another owner modified a facility they do not own',
  'Another owner modified a court they do not own',
  'Another owner modified hours they do not own',
  'Another owner modified pricing they do not own',
  'Another owner changed a booking outside their facility',
  'Overlapping booking unexpectedly succeeded',
  'Off-grid booking unexpectedly succeeded',
  'Blackout slot was incorrectly exposed',
  'Booking amount snapshot changed unexpectedly',
  'Expected create, confirm, and cancel audit events'
]) {
  assert.ok(sportsSmoke.includes(scenario), 'Missing PostgreSQL smoke scenario: ' + scenario);
}

for (const rpc of ['sports_get_court_availability','sports_create_booking','sports_list_my_bookings','sports_customer_cancel_booking']) {
  assert.ok(sportsCustomer.includes(rpc), 'Customer sports page is missing RPC: ' + rpc);
}
for (const rpc of ['sports_list_my_bookings','sports_owner_update_booking','sports_admin_list_facilities','sports_admin_set_facility_approval']) {
  assert.ok(sportsOwner.includes(rpc), 'Owner/admin sports page is missing RPC: ' + rpc);
}
assert.match(sportsOwner, /owner_user_id:user\.id/);
assert.doesNotMatch(sportsOwner, /is_approved\s*:\s*true/, 'Facility owners must not be able to self-approve');
assert.match(sportsOwner, /upsert\(payload,\{onConflict:'court_id,weekday'\}\)/);
assert.match(sportsCustomer, /id="sportFilter"/);
assert.match(sportsCustomer, /q=q\.in\('id',ids\)/, 'Sport filter must restrict facilities to those with active matching courts');
assert.match(sportsCustomer, /sports_create_booking/);
assert.match(sportsOwner, /sports_owner_update_booking/);
assert.match(sportsSql, /returns table\([\s\S]*?is_customer boolean\)/);
assert.doesNotMatch(sportsSql, /returns table\([\s\S]*?customer_user_id uuid\)/, 'Booking list RPC must not expose customer auth UUIDs');
assert.match(sportsCustomer, /x\.is_customer===true/);


for (const required of [
  'private.notify_sports_booking',
  'private.queue_maaref_notification',
  'sports-booking-created:',
  'sports-booking-status:',
  'sports-owner.html',
  'sports.html',
  "'Africa/Cairo'"
]) {
  assert.ok(sportsNotifications.includes(required), 'Missing sports notification safeguard: ' + required);
}
for (const scenario of [
  'New sports booking did not notify the facility owner',
  'Owner confirmation did not notify the customer',
  'Customer cancellation did not notify the facility owner',
  'Owner received a redundant notification for their own action',
  'Customer received a redundant notification for their own action'
]) {
  assert.ok(sportsNotificationsSmoke.includes(scenario), 'Missing sports notification smoke scenario: ' + scenario);
}
assert.match(sportsConcurrency, /psql .*session-a\.sql[\s\S]*psql .*session-b\.sql/);
assert.match(sportsConcurrency, /exclusion constraint/);
assert.match(sportsCustomer, /maaref-notifications\.js/);
assert.match(sportsOwner, /maaref-notifications\.js/);

assert.ok(!sportsSmoke.split('\n').some(line => ['do $','end $;'].includes(line.trim())), 'PostgreSQL smoke blocks must use matching dollar-quote delimiters');

 
// Recurring employee-commute offers must release rejected/expired seats and
// restore request/occurrence state instead of leaving a request falsely allocated.
assert.match(commuteRecoverySql, /create or replace function public\.bus_commute_refresh_request_allocation_status/i);
assert.match(commuteRecoverySql, /set status = case[\s\S]*then 'allocated'[\s\S]*then 'partially_allocated'[\s\S]*else 'submitted'/i);
assert.match(commuteRecoverySql, /a\.status in \('offered', 'accepted'\)[\s\S]*a\.expires_at > now\(\)/i);
assert.match(commuteRecoverySql, /set status = 'scheduled'[\s\S]*o\.status = 'offered'/i);
assert.match(commuteRecoverySql, /if v_allocation\.expires_at <= now\(\)[\s\S]*bus_commute_refresh_request_allocation_status/i);
assert.match(commuteRecoverySql, /if not p_accept then[\s\S]*bus_commute_refresh_request_allocation_status/i);
assert.match(commuteRecoverySql, /security definer[\s\S]{0,80}set search_path = ''/i);
assert.match(commuteRecoverySql, /revoke all on function public\.bus_commute_driver_respond_allocation\(uuid, boolean\)[\s\S]*grant execute[\s\S]*to authenticated/i);

console.log('Booking static safeguards verified: bus request states plus sports overlap, approval, server pricing, RLS, and RPC-only booking controls.');

 
assert.match(commuteRecoverySql, /pg_get_constraintdef\(c\.oid\) = 'UNIQUE \(passenger_id, occurrence_id\)'/i,
  'Rejected/expired passenger allocations must be eligible for a later re-offer');
assert.ok(!commuteSmoke.split('\n').some(line => ['do $','end $;'].includes(line.trim())),
  'Commute PostgreSQL smoke blocks must use matching dollar-quote delimiters');
assert.match(commuteRecoverySql, /a\.status='accepted' or \(a\.status='offered' and a\.expires_at>now\(\)\)/i,
  'Only accepted or unexpired offers may reserve passenger seats');
assert.match(commuteRecoverySql, /bus_commute_driver_offer_passengers[\s\S]*?for update[\s\S]*?bus_commute_allocation_passengers/i,
  'Offer creation must serialize driver capacity before writing passenger allocations');
assert.match(commuteRecoverySql, /rejected\/expired history is retained without blocking a later valid re-offer/i,
  'Document the recurring commute re-offer contract');

 
assert.match(commuteRecoverySql, /create or replace function public\.bus_commute_driver_list_open_requests\(\s*p_occurrence_id\s+uuid\s*\)/i,
  'Approved drivers need an authorized list of group requests matching their own occurrence');
assert.match(commuteRecoverySql, /where id=p_occurrence_id and driver_id=v_uid[\s\S]*status in \('scheduled','offered'\)/i,
  'Driver request listing must be restricted to their own scheduled occurrence');
assert.match(commuteRecoverySql, /jsonb_build_object\('id',p\.id,'display_name',p\.display_name\)/i,
  'Driver roster must return passenger names and allocation IDs without account IDs or contact data');
assert.match(commuteRecoverySql, /revoke all on function public\.bus_commute_driver_list_open_requests\(uuid\)[\s\S]*grant execute[\s\S]*to authenticated/i,
  'Driver request listing must be authenticated-only');


// Recurring employee transport has a discoverable, RPC-backed customer/driver workspace.
assert.match(bus, /href="\.\/bus-commute\.html"/, 'Bus booking page must link to recurring employee transport');
assert.match(commutePage, /bus_commute_driver_create_line/);
assert.match(commutePage, /bus_commute_ensure_occurrences/);
assert.match(commutePage, /bus_commute_submit_group_request/);
assert.match(commutePage, /bus_commute_driver_list_open_requests/);
assert.match(commutePage, /bus_commute_driver_offer_passengers/);
assert.match(commutePage, /bus_commute_driver_respond_allocation/);
assert.match(commutePage, /bus_commute_requester_list_status/, 'Organization status view must use the owner-scoped RPC');
assert.match(commutePage, /data-tab="requestTab"/);
assert.match(commutePage, /data-tab="driverTab"/);
assert.match(commutePage, /15 دقيقة/);

 
// Recurring commute lines are administered only through permission-checked RPCs.
assert.match(busAdmin, /bus_commute_admin_list_lines/);
assert.match(busAdmin, /bus_commute_admin_set_line_status/);
assert.match(busAdmin, /id="recurringCommuteAdmin"/);
assert.match(busAdmin, /data-commute-status="active"/);
assert.match(commuteAdminSql, /admin_check_platform_permission\('transport\.read'\)/i);
assert.match(commuteAdminSql, /admin_check_platform_permission\('transport\.manage'\)/i);
assert.match(commuteAdminSql, /create or replace function public\.bus_commute_admin_list_lines\(\)/i);
assert.match(commuteAdminSql, /create or replace function public\.bus_commute_admin_set_line_status\([\s\S]*p_status text/i);
assert.match(commuteAdminSql, /approval_status <> 'approved'[\s\S]*vehicle_seats/i);
assert.match(commuteAdminSql, /paired_route_id is distinct from/i);
assert.match(commuteAdminSql, /v_schedule_count <> 2/i);
assert.match(commuteAdminSql, /revoke all on function public\.bus_commute_admin_set_line_status\(uuid,text\)[\s\S]*grant execute[\s\S]*to authenticated/i);
 
// Organization tracking must be owner-scoped and reveal only the latest
// passenger allocation plus useful driver/vehicle/capacity data.
assert.match(commuteRequesterSql, /create or replace function public\.bus_commute_requester_list_status\(\)/i);
assert.match(commuteRequesterSql, /where r\.requester_user_id=v_uid/i);
assert.match(commuteRequesterSql, /order by a\.offered_at desc[\s\S]*limit 1/i);
assert.match(commuteRequesterSql, /vehicle_seats[\s\S]*accepted_seats[\s\S]*offered_seats[\s\S]*remaining_seats/i);
assert.match(commuteRequesterSql, /revoke all on function public\.bus_commute_requester_list_status\(\)[\s\S]*grant execute[\s\S]*to authenticated/i);
assert.doesNotMatch(commuteRequesterSql, /returns table\([\s\S]*?user_id uuid/i,
  'Requester tracking must not expose driver or passenger account UUIDs');
assert.match(commuteSmoke, /Daily requester tracking did not return three passengers for each of two service dates/);
assert.match(commuteSmoke, /Requester tracking did not expose the accepted driver, vehicle and remaining capacity/);
assert.match(commutePage, /bus_commute_requester_list_status/);
assert.match(commutePage, /إجمالي سجلات الركاب اليومية/);
assert.match(commutePage, /مقاعد مقبولة/);
assert.match(commuteSameDateSql, /generate_series\(r\.starts_on::timestamp,r\.ends_on::timestamp,interval '1 day'\)/i,
  'Organization tracking must expand the request into each calendar service date');
assert.match(commuteSameDateSql, /calendar\.service_date/i,
  'Each passenger status must be tied to a specific service date');
assert.match(commuteSameDateSql, /where r\.requester_user_id=v_uid/i,
  'Daily requester tracking must remain scoped to the signed-in organization');
assert.match(commutePage, /إجمالي سجلات الركاب اليومية/);
assert.match(commutePage, /byDate/);
assert.match(commuteSmoke, /Daily requester tracking did not return three passengers for each of two service dates/);
assert.match(commuteSmoke, /Daily requester tracking did not show all passengers as unassigned on the second service date/);




// Same-date passenger reservations must serialize across drivers/occurrences,
// and expired/rejected history must not block a fresh offer.
assert.match(commuteSameDateSql, /order by p\.id[\s\S]*for update/i,
  'Competing drivers must lock passenger rows in deterministic order');
assert.match(commuteSameDateSql, /occupied\.service_date=v_occurrence\.service_date/i,
  'Duplicate passenger checks must cover every occurrence on the same service date');
assert.match(commuteSameDateSql, /a\.status='accepted' or \(a\.status='offered' and a\.expires_at>now\(\)\)/i,
  'Only accepted and unexpired offers may reserve a passenger');
assert.match(commuteSameDateSql, /bus_commute_driver_list_open_requests[\s\S]*occupied\.service_date=v_occurrence\.service_date/i,
  'Drivers must not see passengers already reserved by another vehicle that day');
assert.match(commuteSameDateSql, /revoke all on function public\.bus_commute_driver_offer_passengers\(uuid,uuid,uuid\[\]\)[\s\S]*grant execute[\s\S]*to authenticated/i);
assert.match(commuteSmoke, /Same-date driver roster did not hide the passenger already accepted by another vehicle/);
assert.match(commuteSmoke, /Duplicate same-date passenger offer unexpectedly succeeded/);
assert.match(commuteSmoke, /Second driver could not accept an unallocated passenger on the same service date/);

assert.match(commuteManagementSql, /bus_commute_requester_manage_passenger/);
assert.match(commuteManagementSql, /bus_commute_requester_cancel_service_day/);
assert.match(commuteManagementSql, /bus_commute_requester_reopen_unallocated_day/);
assert.match(commuteManagementSql, /requester_user_id=v_uid/i);
assert.match(commuteManagementSql, /is_active boolean not null default true/i);
assert.match(commuteManagementSql, /bus_commute_request_change_log/);
assert.match(commuteManagementSql, /bus_commute_cancelled_service_days/);
assert.match(commuteManagementSql, /accepted.*لا يمكن إلغاء هذا اليوم/s);
assert.ok(commuteManagementSql.includes('revoke all on function public.bus_commute_requester_manage_passenger'));
assert.ok(commuteManagementSql.includes('grant execute on function public.bus_commute_requester_manage_passenger'));
assert.ok(commuteManagementSql.includes('to authenticated'));
assert.match(commutePage, /data-commute-action="rename"/);
assert.match(commutePage, /data-commute-action="remove"/);
assert.match(commutePage, /data-commute-action="cancel-day"/);
assert.match(commutePage, /data-commute-action="reopen-day"/);
assert.match(commutePage, /bus_commute_requester_reopen_unallocated_day/);
assert.ok(commuteSmoke.includes('Passenger rename/removal audit history was not preserved'));
assert.match(commuteSmoke, /Cancelling a day with accepted seats unexpectedly succeeded/);
assert.match(commuteSmoke, /Single-day cancellation did not remain visible/);
assert.match(commuteSmoke, /Reopening distribution was not audited/);

