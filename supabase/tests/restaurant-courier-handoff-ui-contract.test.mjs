import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const provider = readFileSync('provider.html', 'utf8');
const courier = readFileSync('courier.html', 'utf8');
const customer = readFileSync('customer.html', 'utf8');
const checkout = readFileSync('restaurant-checkout.html', 'utf8');

// Restaurant side: the partner inbox, explicit accept/decline, and courier assignment
// must all be connected to the supported authorization-aware RPCs.
for (const token of [
  'externalPartnerRequests',
  "list_external_delivery_partner_requests_sla",
  "respond_external_delivery_request",
  "get_delivery_assignment_status",
  "list_delivery_couriers",
  "assign_delivery_courier"
]) assert.ok(provider.includes(token), 'provider workflow missing ' + token);
assert.match(provider, /p_accept:true/, 'restaurant delivery partner acceptance must be explicit');
assert.match(provider, /p_accept:false/, 'restaurant delivery partner decline must be explicit');

// Courier side: assignment acceptance and each forward delivery transition must
// use the dedicated RPCs; delivery completion requires recipient proof.
for (const token of [
  "respond_to_delivery_assignment",
  "confirm_delivery_pickup_location",
  "update_delivery_assignment_status",
  "request_delivery_handoff_code",
  "submit_delivery_handoff_proof",
  "heading_to_pickup",
  "picked_up",
  "heading_to_customer",
  "delivered"
]) assert.ok(courier.includes(token), 'courier lifecycle missing ' + token);
assert.match(courier, /completeDeliveryWithProof\(id,'company'\)/,
  'company courier completion must route through proof collection');
assert.match(courier, /p_confirmation_code:code/,
  'handoff proof must submit the recipient confirmation code');

// Customer side: progress and review must remain scoped and completion-gated.
assert.ok(customer.includes('list_customer_food_order_progress'));
assert.ok(customer.includes('list_customer_food_order_delivery_progress'));
assert.match(customer, /r\.status==='completed'\|\|delivery\?\.delivery_state==='delivered'/,
  'restaurant rating must remain gated on completion');
assert.ok(customer.includes('submit_courier_delivery_rating'));

// Checkout remains closed until the atomic server-side release is approved.
assert.ok(checkout.includes('ATOMIC_FOOD_ORDER_RELEASE_ENABLED'));
assert.match(checkout, /ATOMIC_FOOD_ORDER_RELEASE_ENABLED\s*=\s*false/,
  'atomic checkout release must remain disabled before production validation');

console.log('restaurant → partner company → assigned courier → customer proof UI contract passed; checkout remains fail-closed');
