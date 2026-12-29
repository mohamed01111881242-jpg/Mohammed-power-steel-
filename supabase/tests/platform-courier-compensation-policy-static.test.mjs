import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const migration = readFileSync(
  'supabase/migrations/20261229420000_platform_courier_compensation_policy_and_wallet_idempotency.sql', 'utf8'
);
const admin = readFileSync('admin.html', 'utf8');
const courier = readFileSync('courier.html', 'utf8');
const baseSnapshot = readFileSync(
  'supabase/migrations/20261229400000_restaurant_order_combined_collection_finance.sql', 'utf8'
);

assert.match(migration, /is_active boolean not null default false/i);
assert.match(migration, /platform_courier_compensation_one_active_idx/i);
assert.match(migration, /private\.is_platform_admin\(\)/i);
assert.match(migration, /maaref_admin_create_platform_courier_compensation_policy/i);
assert.match(migration, /maaref_admin_activate_platform_courier_compensation_policy/i);
assert.match(migration, /Compensation policy terms are immutable/i);
assert.match(migration, /where is_active for share/i);
assert.match(migration, /select \* into v_existing[\s\S]*?where food_order_request_id=new\.food_order_request_id[\s\S]*?if found then[\s\S]*?return new;/i,
  'collection retries must preserve the original immutable compensation split after policy changes');

assert.match(migration, /delivery_fee_settlements/i);
assert.match(migration, /courier_payable_egp/i);
assert.match(migration, /company_payable_egp/i);
assert.match(migration, /maaref_delivery_revenue_egp/i);
assert.match(migration, /restaurant_order_compensation_ledger/i);
assert.match(migration, /platform_courier_wallet_ledger_source_key_uidx/i);
assert.match(migration, /on conflict\(source_key\) do nothing/i);
const compensationLedgerFunction = migration.match(/create or replace function private\.post_restaurant_order_compensation_ledger\(\)([\s\S]*?)\$function\$;/i)?.[1] || '';
const walletAfterCollectionFunction = migration.match(/create or replace function private\.post_platform_courier_wallet_after_cash_collection\(\)([\s\S]*?)\$function\$;/i)?.[1] || '';
assert.doesNotMatch(compensationLedgerFunction, /insert into public\.platform_courier_wallet_ledger/i,
  'delivery completion must not credit the wallet before cash collection');
assert.match(walletAfterCollectionFunction, /insert into public\.platform_courier_wallet_ledger/i);
assert.match(migration, /after insert on public\.restaurant_order_collection_events/i);
assert.match(migration, /new\.event_type<>'cash_collected'/i);
assert.match(migration, /new\.amount_egp is distinct from v_snapshot\.customer_collection_total_egp/i);
assert.match(migration, /status in \('approved','paid'\)/i);
assert.match(migration, /available_balance',greatest\(0,v_credit-v_debit-v_reserved\)/i);
assert.match(migration, /restaurant-order-platform-courier-earning:/i);
assert.doesNotMatch(migration, /marsool_finance_ledger/i);

assert.match(admin, /platformCourierCompensationPolicyForm/);
assert.match(admin, /maaref_admin_create_platform_courier_compensation_policy/);
assert.match(admin, /maaref_admin_activate_platform_courier_compensation_policy/);
assert.match(admin, /حصة المندوب من أجرة التوصيل/);
assert.match(admin, /لا توجد نسبة افتراضية/);
assert.match(courier, /data\.courier_payable_egp/);
assert.match(courier, /مستحق المندوب بعد تطبيق السياسة المعتمدة/);
assert.match(baseSnapshot, /maaref_platform_courier/);
for (const [i, match] of [...admin.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/gi)].entries()) {
  if (match[1].trim()) assert.doesNotThrow(() => new Function(match[1]), `admin inline script \${i} must parse`);
}
for (const [i, match] of [...courier.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/gi)].entries()) {
  if (match[1].trim()) assert.doesNotThrow(() => new Function(match[1]), `courier inline script \${i} must parse`);
}
console.log('Platform courier policy, immutable compensation snapshot, and wallet idempotency checks passed.');
