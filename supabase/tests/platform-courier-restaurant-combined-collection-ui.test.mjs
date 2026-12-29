import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const html = readFileSync('courier.html', 'utf8');
const migration = readFileSync(
  'supabase/migrations/20261229400000_restaurant_order_combined_collection_finance.sql', 'utf8'
);
assert.match(html, /مطعم\|وجبة\|طعام\|خارجي/, 'company-partner restaurant deliveries use the same collection action');
assert.match(html, /data-restaurant-collection=/,
  'delivered Maaref platform courier restaurant tasks must expose collection review');
assert.match(html, /maaref_create_restaurant_delivery_collection_snapshot/,
  'courier UI must request server-calculated food plus delivery snapshot');
assert.match(html, /maaref_record_restaurant_order_cash_collection/,
  'courier UI must explicitly confirm actual customer cash collection');
assert.match(html, /restaurant-cash-collected:/,
  'collection retries must reuse a deterministic idempotency key');
assert.match(html, /تأكيد أن العميل دفع الإجمالي نقدًا/,
  'courier must confirm collection only after actual receipt');
assert.match(html, /data\.collection_status==='cash_collected'/,
  'UI must not offer a second collection after a successful prior collection');
assert.match(migration, /status='delivered'/,
  'snapshot and collection remain gated on verified completed delivery');
assert.match(migration, /platform_courier_user_id.*v_actor|v_actor.*platform_courier_user_id/s,
  'only the assigned Maaref platform courier can create/record the snapshot');
assert.match(migration, /marsool_delivery_requests/i,
  'Marsool is excluded from Maaref restaurant collection');
console.log('Maaref platform courier combined restaurant cash collection UI checks passed.');
