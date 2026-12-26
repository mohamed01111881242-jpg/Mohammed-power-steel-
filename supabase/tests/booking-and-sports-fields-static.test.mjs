import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const bus = readFileSync('bus.html', 'utf8');
const busAdmin = readFileSync('bus-admin.html', 'utf8');
const spec = readFileSync('docs/BOOKINGS_AND_SPORTS_FIELDS_FOUNDATION.md', 'utf8');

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
assert.match(bus, /لا يوجد سعر معتمد لهذا الجزء من خط السير/);
assert.match(busAdmin, /from\('bus_bookings'\)/);
assert.match(busAdmin, /busBookingCount|bookingCount/);

// Sports facilities are deliberately a separate timed-resource product.
// These assertions keep the implementation spec explicit about safety gates.
for (const required of [
  'sports_facilities', 'sports_courts', 'sports_court_hours',
  'sports_court_pricing', 'sports_court_blackouts', 'sports_bookings',
  'sports_booking_events', 'PostgreSQL', 'RLS', 'Africa/Cairo',
  'طلبان متزامنان', 'الحجز المؤقت المنتهي', 'لا نضيف بوابة دفع'
]) {
  assert.ok(spec.includes(required), 'Missing sports booking requirement: ' + required);
}

console.log('Booking static safeguards verified: bus request states/RPCs and sports booking concurrency/privacy requirements.');
