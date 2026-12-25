import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, unlinkSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';

const html = readFileSync('restaurant-checkout.html', 'utf8');
assert.match(html, /const ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false/);
assert.match(html, /db\.rpc\('create_food_order_atomic_v2'/);
assert.match(html, /maaref_food_order_idempotency_key/);
assert.match(html, /sessionStorage\.setItem\('maaref_food_order_idempotency_key'/);
assert.match(html, /sessionStorage\.removeItem\('maaref_food_order_idempotency_key'/);
const keyRemove=html.indexOf("sessionStorage.removeItem('maaref_food_order_idempotency_key')");
const finalized=html.indexOf('orderFinalized=true',html.indexOf("db.rpc('create_food_order_atomic_v2'"));
assert.ok(keyRemove>finalized,'idempotency key must only be cleared after the atomic RPC returns a committed request');
const submitCatch=html.indexOf("}catch(err){",finalized);
const submitFinally=html.indexOf("}finally{submitting=false",submitCatch);
assert.ok(submitCatch>finalized&&submitFinally>submitCatch,'checkout error/finally handler must exist');
assert.doesNotMatch(html.slice(submitCatch,submitFinally),/removeItem\('maaref_food_order_idempotency_key'\)/,
  'ambiguous or failed checkout must retain the same idempotency key for safe retry');
assert.match(html, /رقم الطلب: '\+orderCreatedId/);
assert.doesNotMatch(html, /db\.from\('service_requests'\)\.insert/);
assert.doesNotMatch(html, /db\.from\('restaurant_order_items'\)\.insert/);
assert.doesNotMatch(html, /db\.rpc\('save_food_order_handoff'/);

const customer = readFileSync('customer.html', 'utf8');
const handlerStart = customer.indexOf('async function handleCustomerRequestSubmit');
const foodRedirect = customer.indexOf("if($('#requestKind').value==='food_order')", handlerStart);
const legacyRequestInsert = customer.indexOf("db.from('service_requests').insert", handlerStart);
assert.ok(handlerStart >= 0 && foodRedirect > handlerStart && legacyRequestInsert > foodRedirect,
  'customer request handler must route food orders before any legacy request insert');
assert.match(customer.slice(foodRedirect, legacyRequestInsert), /location\.href='\.\/restaurant-checkout\.html'/);
assert.match(customer, /restaurantCart\.push\(\{cartKey,name:item\.name,itemId:item\.id,variantName:variant\?\.name\|\|'السعر الأساسي'/);
assert.match(customer, /addons:chosen/);
assert.match(html, /menu_item_id:x\.itemId\|\|null/);
assert.match(html, /variant_name:x\.variantName\|\|'السعر الأساسي'/);
assert.ok(html.includes("addons:(x.addons||[]).map(a=>String(a.name||''))"),
  'checkout must serialize add-on names, not client-supplied prices');

const inlineScripts = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)];
assert.equal(inlineScripts.length, 1, 'expected one inline checkout script');
const temp = join(tmpdir(), 'maaref-restaurant-checkout-inline.js');
writeFileSync(temp, inlineScripts[0][1]);
const syntax = spawnSync(process.execPath, ['--check', temp], { encoding: 'utf8' });
unlinkSync(temp);
assert.equal(syntax.status, 0, syntax.stderr || syntax.stdout);
console.log('checkout static safety and inline JavaScript syntax checks passed');
