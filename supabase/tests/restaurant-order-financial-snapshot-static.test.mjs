import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';

const migration = readFileSync(
  'supabase/migrations/20261229400000_restaurant_order_combined_collection_finance.sql', 'utf8'
);
assert.match(migration, /restaurant_order_financial_snapshots/i);
assert.match(migration, /food_subtotal_egp\s*\+\s*delivery_fee_egp/i);
assert.match(migration, /single_customer_collection_food_plus_delivery/i);
assert.match(migration, /platform_delivery_assignments/i);
assert.match(migration, /delivery_courier_assignments/i);
assert.match(migration, /courier_lane text not null check/i);
assert.match(migration, /delivery_company_assignment_id/i);
assert.match(migration, /status='delivered'/i);
assert.match(migration, /marsool_delivery_requests/i);
assert.match(migration, /delivery_courier_assignments/i);
assert.match(migration, /restaurant_order_items/i);
assert.match(migration, /delivery_fee_egp/i);
assert.match(migration, /on conflict\(food_order_request_id\) do nothing/i);
assert.match(migration, /on conflict\(source_key\) do nothing/i);
assert.match(migration, /idempotency_key text not null unique/i);
assert.match(migration, /maaref_record_restaurant_order_cash_collection/i);
assert.match(migration, /maaref_create_restaurant_delivery_collection_snapshot/i);
assert.match(migration, /parent_request_id.*food_order/i);
assert.match(migration, /'collection_status',case when exists/i);
assert.match(migration, /restaurant_food_payable/i);
assert.match(migration, /delivery_fee_gross/i);
assert.match(migration, /reject_restaurant_order_finance_mutation/i);
assert.match(migration, /maaref_platform_courier/i);
assert.match(migration, /marsool_lane_included',false/i);
assert.match(migration, /delivery_company_lane_included',v_courier_lane='delivery_company'/i);
assert.match(migration, /Does not infer courier, delivery-company, or platform net allocation/i);
assert.match(migration, /courier_lane='delivery_company'/i);
assert.match(migration, /delivery_company_assignment_id/i);
assert.doesNotMatch(migration, /marsool_finance_ledger/i,
  'restaurant direct-courier accounting must never write to Marsool ledger');
assert.doesNotMatch(migration, /marsool_finance_ledger/i,
  'restaurant accounting must never write to Marsool ledger');
assert.doesNotMatch(migration, /delivery_fee_settlements/i,
  'direct Maaref courier accounting must not reuse delivery-company settlement rows');

assert.match(migration, /food_plus_delivery_single_collection/i);
console.log('Restaurant combined collection snapshot and ledger boundary checks passed.');
