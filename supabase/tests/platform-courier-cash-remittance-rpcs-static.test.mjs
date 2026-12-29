import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const rpc = readFileSync(new URL('../proposals/platform-courier-cash-remittance-rpcs-proposal.sql', import.meta.url), 'utf8');
const storage = readFileSync(new URL('../proposals/platform-courier-cash-remittance-proposal.sql', import.meta.url), 'utf8');
const completion = readFileSync(new URL('../proposals/platform-courier-completion-snapshot-proposal.sql', import.meta.url), 'utf8');
const wrapper = readFileSync(new URL('../proposals/platform-courier-collection-from-snapshot-proposal.sql', import.meta.url), 'utf8');

test('collection RPC is courier-owned, delivered-only, and idempotent', () => {
  assert.match(rpc, /a\.courier_user_id=v_user/);
  assert.match(rpc, /v_assignment\.status<>'delivered'/);
  assert.match(rpc, /on conflict\(idempotency_key\) do nothing/);
  assert.match(rpc, /Idempotency key was already used with different collection data/);
});

test('client collection entrypoint derives payment expectation from immutable snapshot', () => {
  assert.match(wrapper, /restaurant_order_payment_snapshots/);
  assert.match(wrapper, /public\.record_platform_courier_collection\(/);
  assert.match(wrapper, /grant execute on function public\.record_my_platform_courier_collection_from_snapshot[\s\S]*?to authenticated/);
  assert.match(rpc, /revoke all on function public\.record_platform_courier_collection\([\s\S]*?from public,anon,authenticated/);
});

test('online and unknown collections cannot create cash liabilities', () => {
  assert.match(rpc, /p_payment_method<>'cash'/);
  assert.match(rpc, /v_event\.payment_method<>'cash'/);
  assert.match(rpc, /Only verified collection events may be assessed/);
});

test('remittance assessment uses immutable quote and persisted item quantities', () => {
  assert.match(rpc, /platform_courier_delivery_completion_facts/);
  assert.match(rpc, /sum\(i\.quantity\)/);
  assert.match(rpc, /sum\(i\.line_total_egp\)/);
  assert.match(rpc, /least\(v_expected_product_fee_piasters,1200\)/);
  assert.match(rpc, /round\(v_event\.courier_cash_delivery_component_piasters\*0\.15\)/);
  assert.match(rpc, /v_destination_delta_piasters/);
  assert.match(rpc, /customer-approved destination increases/);
});

test('receipt posting serializes per courier and rejects over-allocation', () => {
  assert.match(rpc, /platform_courier_profiles[\s\S]*?for update/);
  assert.match(rpc, /Receipt allocation exceeds outstanding obligation/);
  assert.match(rpc, /Duplicate obligation IDs are not allowed/);
  assert.match(rpc, /platform_courier_remittance_allocations/);
});

test('receipt and obligation reversals are finance-only compensating entries', () => {
  assert.match(rpc, /reverse_platform_courier_remittance_receipt/);
  assert.match(rpc, /reverse_platform_courier_remittance_obligation/);
  assert.match(rpc, /platform_courier_remittance_reversals/);
  assert.match(rpc, /Finance manage permission required/);
});

test('all privileged RPCs are explicitly revoked from public and anon', () => {
  assert.equal((rpc.match(/revoke all on function public\./g) || []).length, 6);
  assert.equal((rpc.match(/grant execute on function public\./g) || []).length, 5);
  assert.match(rpc, /revoke all on function public\.record_platform_courier_collection\([\s\S]*?from public,anon,authenticated/);
  assert.match(rpc, /Internal helper: only the snapshot-derived SECURITY DEFINER wrapper may invoke this RPC/);
});

test('collection evidence immutability covers the component breakdown', () => {
  assert.match(storage, /old\.courier_cash_delivery_component_piasters=new\.courier_cash_delivery_component_piasters/);
  assert.match(storage, /old\.courier_cash_product_unit_component_piasters=new\.courier_cash_product_unit_component_piasters/);
  assert.match(completion, /awaiting_financial_ledger_validation/);
});

console.log('Platform courier cash-remittance RPC static contract passed.');
