import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const html = readFileSync('restaurant-checkout.html', 'utf8');

assert.match(html, /const ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false/,
  'atomic checkout must remain fail-closed until production rollout approval');
assert.match(html, /db\\.rpc\\('create_food_order_atomic_v3'/,
  'checkout must use the trusted-quote atomic RPC');
assert.match(html, /p_delivery_quote_id:deliveryQuote\\.quote_id/,
  'checkout must bind the server-issued route quote to the atomic order');
assert.match(html, /maaref_food_order_idempotency_key/,
  'checkout must persist an idempotency key across ambiguous retries');
assert.match(html, /sessionStorage\\.setItem\\('maaref_food_order_idempotency_key'/,
  'checkout must persist the idempotency key before the request');
assert.match(html, /sessionStorage\\.removeItem\\('maaref_food_order_idempotency_key'/,
  'checkout may clear the idempotency key only after success');
assert.match(html, /sessionStorage\\.setItem\\('maaref_food_order_payload_fingerprint'/,
  'checkout must bind retry identity to the exact checkout payload');
const releaseGuard = html.indexOf('if(!ATOMIC_FOOD_ORDER_RELEASE_ENABLED)');
const rpc = html.indexOf("db.rpc('create_food_order_atomic_v3'");
const finalized = html.indexOf('orderFinalized=true', rpc);
const keyRemove = html.indexOf("sessionStorage.removeItem('maaref_food_order_idempotency_key')");
const fingerprintRemove = html.indexOf("sessionStorage.removeItem('maaref_food_order_payload_fingerprint')");
assert.ok(releaseGuard >= 0 && rpc > releaseGuard,
  'release guard must stop checkout before the atomic RPC while rollout is disabled');
assert.ok(rpc >= 0 && finalized > rpc && keyRemove > finalized && fingerprintRemove > finalized,
  'retry identity may only be cleared after the atomic RPC returns a committed order');
const catchAt = html.indexOf('}catch(err){', finalized);
const finallyAt = html.indexOf('finally{submitting=false', catchAt);
assert.ok(catchAt > finalized && finallyAt > catchAt,
  'checkout error/finally handling must exist');
assert.doesNotMatch(html.slice(catchAt, finallyAt),
  /removeItem\\('maaref_food_order_(?:idempotency_key|payload_fingerprint)'\\)/,
  'ambiguous failures must retain the same retry identity');
assert.match(html, /إتمام الطلب متوقف مؤقتًا لحماية طلبك/,
  'customer must see a clear disabled-state message');
assert.doesNotMatch(html, /db\\.from\\('service_requests'\\)\\.insert/,
  'legacy non-atomic parent order insert must be removed');
assert.doesNotMatch(html, /db\\.from\\('restaurant_order_items'\\)\\.insert/,
  'legacy non-atomic item insert must be removed');
assert.doesNotMatch(html, /db\\.rpc\\('save_food_order_handoff'/,
  'legacy separate handoff RPC must be removed');
console.log('restaurant checkout atomic v3 trusted-quote client fail-closed and idempotency checks passed');
