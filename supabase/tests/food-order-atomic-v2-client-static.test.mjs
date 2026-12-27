import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const html = readFileSync('restaurant-checkout.html', 'utf8');

assert.match(html, /const ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false/,
  'atomic checkout must remain fail-closed until production rollout approval');
assert.match(html, /db\.rpc\('create_food_order_atomic_v2'/,
  'checkout must use the single atomic RPC');
assert.match(html, /maaref_food_order_idempotency_key/,
  'checkout must persist an idempotency key across ambiguous retries');
assert.match(html, /maaref_food_order_payload_fingerprint/,
  'checkout must bind the retry key to the exact submitted payload');
assert.match(html, /savedFingerprint!==payloadFingerprint/,
  'changed cart, contact, or delivery data must receive a new idempotency key');
assert.match(html, /else if\\(!savedFingerprint\\)/,
  'legacy ambiguous retries must retain their previously persisted key once');
assert.match(html, /sessionStorage\.setItem\('maaref_food_order_payload_fingerprint'/,
  'checkout must persist the payload fingerprint before the request');
assert.match(html, /sessionStorage\.removeItem\('maaref_food_order_payload_fingerprint'\)/,
  'checkout may clear the fingerprint only after successful order creation');
assert.match(html, /sessionStorage\.setItem\('maaref_food_order_idempotency_key'/,
  'checkout must persist the idempotency key before the request');
assert.match(html, /sessionStorage\.removeItem\('maaref_food_order_idempotency_key'/,
  'checkout may clear the idempotency key only after success');
const rpc = html.indexOf("db.rpc('create_food_order_atomic_v2'");
const finalized = html.indexOf('orderFinalized=true', rpc);
const keyRemove = html.indexOf("sessionStorage.removeItem('maaref_food_order_idempotency_key')");
assert.ok(rpc >= 0 && finalized > rpc && keyRemove > finalized,
  'idempotency key must only be cleared after the atomic RPC returns a committed order');
const catchAt = html.indexOf('}catch(err){', finalized);
const finallyAt = html.indexOf('finally{submitting=false', catchAt);
assert.ok(catchAt > finalized && finallyAt > catchAt,
  'checkout error/finally handling must exist');
assert.doesNotMatch(html.slice(catchAt, finallyAt),
  /removeItem\('maaref_food_order_idempotency_key'\)/,
  'ambiguous failures must retain the same idempotency key for safe retry');
assert.match(html, /if\(!ATOMIC_FOOD_ORDER_RELEASE_ENABLED\)/,
  'submit handler must stop before any network write while the release flag is false');
assert.match(html, /إتمام الطلب متوقف مؤقتًا لحماية طلبك/,
  'customer must see a clear disabled-state message');
assert.doesNotMatch(html, /db\.from\('service_requests'\)\.insert/,
  'legacy non-atomic parent order insert must be removed');
assert.doesNotMatch(html, /db\.from\('restaurant_order_items'\)\.insert/,
  'legacy non-atomic item insert must be removed');
assert.doesNotMatch(html, /db\.rpc\('save_food_order_handoff'/,
  'legacy separate handoff RPC must be removed');
console.log('restaurant checkout atomic client fail-closed and idempotency checks passed');
