import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const sql = readFileSync('supabase/proposals/platform-courier-collection-from-snapshot-proposal.sql','utf8');
const courier = readFileSync('courier.html','utf8');
const destinationChanges = readFileSync('supabase/proposals/food-order-destination-change-proposal-2026-12-27.sql','utf8');
const lower = sql.toLowerCase();

for (const token of [
  'record_my_platform_courier_collection_from_snapshot',
  'auth.uid()',
  'a.courier_user_id=v_user',
  "v_assignment.status<>'delivered'",
  'public.restaurant_order_payment_snapshots',
  'v_snapshot.expected_customer_amount_piasters',
  'v_expected_customer_amount_piasters :=',
  'v_expected_delivery_fee_piasters :=',
  'v_destination_delta_piasters',
  'sum(e.incremental_fee_piasters)',
  'from public.restaurant_order_destination_change_events e',
  "v_snapshot.payment_method='cash_on_delivery'",
  "v_snapshot.payment_method='online'",
  'p_cash_collected_piasters>v_expected_customer_amount_piasters',
  'p_cash_delivery_component_piasters>v_expected_delivery_fee_piasters',
  'p_cash_product_unit_component_piasters>v_snapshot.product_unit_fee_piasters',
  'p_cash_delivery_component_piasters+p_cash_product_unit_component_piasters>p_cash_collected_piasters',
  'public.record_platform_courier_collection(',
  'revoke all on function public.record_my_platform_courier_collection_from_snapshot',
  'grant execute on function public.record_my_platform_courier_collection_from_snapshot'
]) assert.ok(lower.includes(token.toLowerCase()), `missing server-side collection safeguard: ${token}`);

assert.match(destinationChanges, /decision text not null default 'accepted' check \(decision='accepted'\)/);
assert.match(destinationChanges, /incremental_fee_piasters bigint not null check \(incremental_fee_piasters >= 0\)/);
assert.doesNotMatch(sql,/p_expected_customer_amount_piasters\s+bigint/i,
  'The caller must not supply the expected customer total.');
assert.doesNotMatch(sql,/insert into public\.platform_courier_remittance_obligations/i,
  'Collection evidence must not itself create an assessed debt.');
for (const id of ['proofCashCollected','proofCashDelivery','proofCashProducts','retryCourierCashRecord','continueWithoutCashRecord']) {
  assert.ok(courier.includes(id), `missing courier cash capture control: ${id}`);
}
assert.ok(courier.includes("db.rpc('record_my_platform_courier_collection_from_snapshot'"));
assert.ok(courier.includes('pending.proofSaved=true'));
assert.ok(courier.includes('pending.collectionKey'));
console.log('Server-derived courier collection and handoff retry static contract passed.');
