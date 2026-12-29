import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const html = readFileSync('restaurant.html', 'utf8');
const migration = readFileSync(
  'supabase/migrations/20261229410000_restaurant_order_collection_status_read.sql', 'utf8'
);
assert.match(html, /maaref_restaurant_list_order_collection_status/,
  'restaurant dashboard must read the authoritative collection status');
assert.match(html, /collectionStatuses/,
  'restaurant orders must retain the per-order collection state');
assert.match(html, /تحصيل العميل/,
  'restaurant managers must see a clear customer collection status');
assert.match(html, /cash_collected/,
  'restaurant UI must distinguish confirmed cash from due collection');
assert.match(migration, /private\.has_org_role/,
  'read RPC must enforce restaurant membership roles');
assert.match(migration, /owner','admin','manager','cashier/,
  'only authorized restaurant finance roles may read collection status');
assert.match(migration, /security definer[\s\S]*set search_path=''/i,
  'read RPC must use a fixed search path');
assert.doesNotMatch(migration, /dropoff_address|pickup_address|dropoff_latitude|pickup_latitude/i,
  'restaurant collection status must not disclose delivery addresses or coordinates');
console.log('Restaurant combined collection status read boundary checks passed.');
