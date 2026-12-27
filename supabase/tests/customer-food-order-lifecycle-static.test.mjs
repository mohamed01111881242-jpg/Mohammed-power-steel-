import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const html = readFileSync('customer.html', 'utf8');

// Customer order history must be scoped to the signed-in user's own organization and requests.
assert.match(html, /\.eq\('organization_id',orgId\)\.eq\('created_by',user\.id\)/,
  'customer order history must be scoped to the current customer');
assert.match(html, /list_customer_food_order_progress/,
  'food orders must load restaurant preparation progress through the customer RPC');
assert.match(html, /list_customer_food_order_delivery_progress/,
  'food orders must load delivery progress through the customer RPC');
for (const state of ['waiting_for_courier','offered','accepted','heading_to_pickup','picked_up','heading_to_customer','delivered','cancelled','declined','failed']) {
  assert.ok(html.includes(state), 'customer delivery tracking must recognize state: ' + state);
}
assert.match(html, /data-restaurant-review-form/,
  'restaurant review form must only be rendered from completed food-order history');
assert.match(html, /r\.status==='completed'\|\|delivery\?\.delivery_state==='delivered'/,
  'restaurant reviews must be gated on a completed or delivered order');
assert.match(html, /db\.from\('provider_reviews'\)\.insert/,
  'restaurant reviews must be persisted through provider_reviews');
assert.match(html, /reviewer_user_id:user\.id/,
  'restaurant review author must be the authenticated customer');
assert.match(html, /moderation_status:'pending'/,
  'new restaurant reviews must enter moderation before public display');
assert.match(html, /submit_courier_delivery_rating/,
  'courier ratings must use the dedicated authorization-aware RPC');
assert.match(html, /pendingCustomerDeliveryRating\.assignment/,
  'courier rating must be bound to the assignment from the rating link');
assert.match(html, /pendingCustomerDeliveryRating\.source/,
  'courier rating must preserve the source scope from the rating link');

console.log('customer food-order tracking, completion-gated reviews, and courier-rating safeguards passed');
