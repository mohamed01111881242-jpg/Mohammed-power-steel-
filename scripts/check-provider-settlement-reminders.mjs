import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const migration = readFileSync(new URL('../supabase/migrations/20261227180000_global_provider_settlement_reminders.sql', import.meta.url), 'utf8');
const notifications = readFileSync(new URL('../maaref-notifications.js', import.meta.url), 'utf8');
const support = readFileSync(new URL('../maaref-support.js', import.meta.url), 'utf8');
const admin = readFileSync(new URL('../admin.html', import.meta.url), 'utf8');
const settlementTests = readFileSync(new URL('../supabase/tests/provider-settlement-reminders.sql', import.meta.url), 'utf8');

test('weekly reminder worker uses Cairo Thursday and the four approved times', () => {
  assert.match(migration, /timezone\('Africa\/Cairo',coalesce\(p_now,now\(\)\)\)/);
  assert.match(migration, /extract\(dow from v_local\)::integer <> 4/);
  for (const time of ['11:00','15:00','19:00','23:00']) {
    assert.ok(migration.includes("time '" + time + "'"), 'missing reminder time ' + time);
  }
  assert.match(migration, /maaref-provider-settlement-reminders-every-minute/);
});

test('reminder events are idempotent per obligation, recipient, Thursday and reminder number', () => {
  assert.match(migration, /unique \(obligation_id, recipient_user_id, reminder_date, reminder_number\)/);
  assert.match(migration, /provider-settlement-reminder:'\|\|v_ob\.id::text\|\|':'\|\|v_date::text\|\|':'\|\|v_number::text/);
  assert.match(migration, /on conflict do nothing returning id into v_event/);
});

test('only reviewed delivery fees and computed bus commission are currently auto-synced', () => {
  assert.match(migration, /new\.party_type <> 'platform'/);
  assert.match(migration, /new\.status='posted'/);
  assert.match(migration, /new\.status='disputed'/);
  assert.match(migration, /new\.status='reversed'/);
  assert.match(migration, /set status='not_due'/);
  assert.match(migration, /'cancelled','not_due'/);
  assert.match(migration, /status in \('disputed','cancelled','not_due'\)/);
  assert.match(migration, /bus_driver_platform_commission/);
  assert.match(migration, /b\.status='boarded'/);
  assert.match(migration, /t\.status='completed'/);
  assert.match(migration, /private\.register_provider_settlement_obligation/);
});

test('payment recording is finance-authorized, capped to remaining balance, and does not charge', () => {
  assert.match(migration, /private\.has_platform_permission\('finance\.manage'\)/);
  assert.match(migration, /Payment exceeds the outstanding amount/);
  assert.match(migration, /provider_settlement_payment_recorded/);
  assert.match(migration, /idempotency_key uuid not null default gen_random_uuid\(\) unique/);
  assert.match(migration, /p_idempotency_key uuid default null/);
  assert.match(migration, /idempotent_replay/);
  assert.match(migration, /status=case when v_paid>=amount_due_egp then 'paid' else 'due' end/);
  assert.doesNotMatch(migration, /stripe|payment_intent|charge_customer/i);
});

test('settled, disputed and cancelled obligations are excluded from reminder delivery', () => {
  assert.match(migration, /where o\.status='due' and o\.amount_due_egp>o\.amount_paid_egp/);
  assert.match(migration, /status in \('disputed','cancelled'\)/);
  assert.match(migration, /then 'paid'/);
});

test('notification carries a visible payment-support action and exact obligation reference', () => {
  assert.match(migration, /'action_label','التواصل مع الدعم بشأن الدفع'/);
  assert.match(migration, /'action_type','provider_settlement_support'/);
  assert.match(notifications, /x\.payload\?\.action_type==='provider_settlement_support'/);
  assert.match(notifications, /data-notification-action/);
  assert.match(notifications, /data-notification-action="'\+x\.id/);
});

test('payment-support action opens a prefilled support ticket linked to the same obligation', () => {
  assert.match(notifications, /select\('id,title,body,target_path,payload,read_at,created_at'\)/);
  assert.match(support, /new URLSearchParams\(location\.search\)\.get\('settlement_id'\)/);
  assert.match(support, /open_support/);
  assert.match(support, /create_provider_settlement_support_case/);
  assert.match(migration, /related_entity_type='provider_settlement_obligation'/);
});

test('providers can open support only for their own user or organization obligation', () => {
  const start = migration.indexOf('create or replace function public.create_provider_settlement_support_case');
  const end = migration.indexOf('grant execute on function public.create_provider_settlement_support_case', start);
  const fn = migration.slice(start, end);
  assert.match(fn, /v_ob\.provider_user_id=\(select auth\.uid\(\)\)/);
  assert.match(fn, /private\.has_org_role\(v_ob\.provider_organization_id,array\['owner','admin','manager'\]\)/);
  assert.match(fn, /errcode='42501'/);
});

test('owner finance page can review provider dues and record verified receipts', () => {
  assert.match(migration, /admin_list_provider_settlement_obligations/);
  assert.match(migration, /private\.has_platform_permission\('finance\.read'\)/);
  assert.match(admin, /id="providerSettlementList"/);
  assert.match(admin, /id="providerSettlementRefresh"/);
  assert.match(admin, /rpc\('admin_list_provider_settlement_obligations'/);
  assert.match(admin, /rpc\('admin_record_provider_settlement_payment'/);
  assert.match(admin, /p_idempotency_key:idempotencyKey/);
  assert.match(admin, /isBusWallet=x\.source_type==='bus_driver_platform_commission'/);
  assert.match(migration, /Bus driver payments must be recorded through the existing bus wallet workflow/);
  assert.match(migration, /bus_wallet_payment_sync_provider_settlement/);
  assert.match(admin, /هل استلمت هذا المبلغ بالفعل وتحققت منه/);
});


test('verified payment stops later reminders and disputed/cancelled/not-due debts are excluded', () => {
  assert.match(settlementTests, /test_stop_after_verified_payment/);
  assert.match(settlementTests, /admin_record_provider_settlement_payment/);
  assert.match(settlementTests, /later reminder was queued after full payment/);
  assert.match(settlementTests, /disputed, cancelled, or not-due obligation was reminded/);
});
