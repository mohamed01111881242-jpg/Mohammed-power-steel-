import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const proposal = readFileSync(new URL('../proposals/platform-courier-cash-remittance-proposal.sql', import.meta.url), 'utf8');
const contract = readFileSync(new URL('./platform-courier-cash-remittance-contract.sql', import.meta.url), 'utf8');
const design = readFileSync(new URL('../../docs/finance/platform-courier-cash-remittance-design-2026-12-27.md', import.meta.url), 'utf8');

test('collection events distinguish cash, online, and unknown and are idempotent', () => {
  assert.match(proposal, /payment_method in \('cash','online','unknown'\)/);
  assert.match(proposal, /payment_method = 'cash' or courier_cash_collected_piasters = 0/);
  assert.match(proposal, /idempotency_key text not null unique/);
});

test('remittance supports partial receipts and allocation references', () => {
  assert.match(proposal, /platform_courier_remittance_obligations/);
  assert.match(proposal, /platform_courier_remittance_receipts/);
  assert.match(proposal, /platform_courier_remittance_allocations/);
  assert.match(proposal, /unique\(receipt_id,obligation_id\)/);
});

test('corrections are append-only compensating events', () => {
  assert.match(proposal, /platform_courier_remittance_reversals/);
  assert.match(proposal, /Financial history is append-only/);
  assert.match(proposal, /guard_platform_courier_remittance_history/);
});

test('financial tables are RLS protected and not directly granted to clients', () => {
  assert.equal((proposal.match(/enable row level security;/g) || []).length, 5);
  assert.equal((proposal.match(/revoke all on public\.platform_courier_/g) || []).length, 5);
  assert.match(contract, /authenticated role must not directly access financial tables/);\n  assert.match(contract, /has_function_privilege\\('authenticated','public\\.record_platform_courier_collection[\\s\\S]*?execute'\\)/);\n  assert.match(contract, /record_my_platform_courier_collection_from_snapshot\\(uuid,bigint,bigint,bigint,text,text\\)/);
});

test('design preserves finance-only posting and blocks unknown collection', () => {
  assert.match(design, /Unknown or unverified collection never creates remittance due/);
  assert.match(design, /Finance-only RPCs/);
  assert.match(design, /existing company-courier 85\/10\/5 settlement path must remain untouched/);
});
