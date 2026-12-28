import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const companyWallet = readFileSync(
  'supabase/migrations/20261201240000_courier_leave_wallet_incentives.sql', 'utf8'
);
const freeDispatch = readFileSync(
  'supabase/tests/fixtures/main-replay-bootstrap/20261203232105_add_platform_free_courier_dispatch.sql', 'utf8'
);
const freeWallet = readFileSync(
  'supabase/tests/fixtures/main-replay-bootstrap/20261203232745_free_courier_wallet_and_payouts.sql', 'utf8'
);
const perOrder = readFileSync(
  'supabase/migrations/20261206033000_courier_per_order_earnings.sql', 'utf8'
);

const companyLedgerStart = companyWallet.indexOf('create table if not exists public.courier_wallet_ledger');
assert.ok(companyLedgerStart >= 0);
const companyLedgerEnd = companyWallet.indexOf('\n);', companyLedgerStart);
assert.ok(companyLedgerEnd > companyLedgerStart);
const companyLedger = companyWallet.slice(companyLedgerStart, companyLedgerEnd + 3);
assert.match(companyLedger, /idempotency_key text/i);
assert.match(companyLedger, /unique\s*\(organization_id,idempotency_key\)/i);
assert.match(companyLedger, /reversal_of uuid/i);

const freeLedgerStart = freeDispatch.indexOf('create table if not exists public.platform_courier_wallet_ledger');
assert.ok(freeLedgerStart >= 0);
const freeLedgerEnd = freeDispatch.indexOf('\n);', freeLedgerStart);
assert.ok(freeLedgerEnd > freeLedgerStart);
const freeLedger = freeDispatch.slice(freeLedgerStart, freeLedgerEnd + 3);
assert.doesNotMatch(freeLedger, /idempotency_key/i);
assert.doesNotMatch(freeLedger, /unique\s*\([^)]*delivery_request_id/i);
assert.match(freeLedger, /status text not null default 'pending'/i);

const freeCompletionStart = freeDispatch.indexOf('create or replace function public.update_platform_delivery_status(');
const freeCompletionEnd = freeDispatch.indexOf('\ncreate or replace function ', freeCompletionStart + 20);
assert.ok(freeCompletionStart >= 0 && freeCompletionEnd > freeCompletionStart);
const freeCompletion = freeDispatch.slice(freeCompletionStart, freeCompletionEnd);
assert.doesNotMatch(freeCompletion, /insert\s+into\s+public\.platform_courier_wallet_ledger/i);

const earningsStart = perOrder.indexOf('create or replace function public.get_my_courier_earnings_by_order(');
assert.ok(earningsStart >= 0);
const earnings = perOrder.slice(earningsStart);
assert.match(earnings, /from public\.platform_courier_wallet_ledger/i);
assert.match(earnings, /status in \('approved','paid'\)/i);
assert.match(earnings, /entry_type in \('earning','bonus','adjustment'\)/i);
assert.doesNotMatch(earnings, /calculate_delivery_price|distance_km|rate_per_km/i,
  'per-order earnings display reads posted ledger entries; it is not the authoritative quote calculator');

assert.match(freeWallet, /admin_post_platform_courier_wallet_entry/i);
assert.match(freeWallet, /insert into public\.platform_courier_wallet_ledger/i,
  'free-courier ledger currently has an administrative posting path');
assert.doesNotMatch(freeWallet, /idempotency_key/i);

const companyCampaignStart = companyWallet.indexOf('create or replace function private.award_completed_courier_campaigns()');
assert.ok(companyCampaignStart >= 0);
const companyCampaignEnd = companyWallet.indexOf('\ncreate or replace function ', companyCampaignStart + 20);
const companyCampaign = companyWallet.slice(companyCampaignStart, companyCampaignEnd);
assert.match(companyCampaign, /public\.delivery_courier_assignments/i);
assert.doesNotMatch(companyCampaign, /public\.platform_delivery_assignments/i,
  'company courier campaign trigger must not be reused for Maaref independent couriers');


const courierUi = readFileSync('courier.html', 'utf8');
const freeTaskStart = courierUi.indexOf('async function loadFreeCourierTasks()');
const freeTaskEnd = courierUi.indexOf('async function ', freeTaskStart + 30);
assert.ok(freeTaskStart >= 0 && freeTaskEnd > freeTaskStart,
  'free courier task renderer must be present and bounded');
const freeTaskRenderer = courierUi.slice(freeTaskStart, freeTaskEnd);
assert.doesNotMatch(freeTaskRenderer, /(?:t|task)\\.(?:net|earned|deductions|amount_egp|delivery_fee|courier_earning)/i,
  'offer and active-task cards must not show a numeric courier earning before an authoritative quote exists');

const earningsUiStart = courierUi.indexOf('async function loadCourierOrderEarnings()');
const earningsUiEnd = courierUi.indexOf('async function ', earningsUiStart + 30);
assert.ok(earningsUiStart >= 0 && earningsUiEnd > earningsUiStart,
  'posted earnings history renderer must be present and bounded');
const earningsUi = courierUi.slice(earningsUiStart, earningsUiEnd);
assert.match(earningsUi, /get_my_courier_earnings_by_order/);
assert.match(earningsUi, /الصافي محسوب من الحركات المسجلة فقط/);

console.log('Courier ledger separation audit passed. Company ledger idempotency is not transferable to the free-courier ledger; earnings remain ledger-derived.');
