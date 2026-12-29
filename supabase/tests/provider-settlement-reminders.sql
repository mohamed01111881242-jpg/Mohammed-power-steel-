-- Disposable-only regression for global provider settlement obligations.
-- All synthetic rows are rolled back; never run against production.
begin;

insert into auth.users (
  id,instance_id,aud,role,email,encrypted_password,email_confirmed_at,
  raw_app_meta_data,raw_user_meta_data,created_at,updated_at
) values
('c3000000-0000-4000-8000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','settlement-provider@maaref.invalid','',now(),'{}','{}',now(),now()),
('c3000000-0000-4000-8000-000000000002','00000000-0000-0000-0000-000000000000','authenticated','authenticated','settlement-other@maaref.invalid','',now(),'{}','{}',now(),now()),
('c3000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000000','authenticated','authenticated','settlement-owner@maaref.invalid','',now(),'{}','{}',now(),now())
on conflict(id) do nothing;

insert into public.platform_admins(user_id,note)
values ('c3000000-0000-4000-8000-000000000003','Disposable settlement payment test')
on conflict(user_id) do nothing;

do $setup$
declare v_obligation uuid;
begin
  v_obligation := private.register_provider_settlement_obligation(
    'test_verified_provider_debt',
    'c3000000-0000-4000-8000-000000000011',
    'professional',
    'c3000000-0000-4000-8000-000000000001',
    null,
    125.50,
    now()
  );
  if v_obligation is null then raise exception 'TEST_FAILURE: obligation registration returned null'; end if;
  perform set_config('test.provider_settlement_obligation_id',v_obligation::text,true);
  if (select count(*) from public.provider_settlement_obligations
      where source_type='test_verified_provider_debt'
        and source_id='c3000000-0000-4000-8000-000000000011') <> 1 then
    raise exception 'TEST_FAILURE: source registration was not idempotent';
  end if;
end;
$setup$;

set local role authenticated;
select set_config('request.jwt.claim.sub','c3000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"c3000000-0000-4000-8000-000000000001","role":"authenticated","email":"settlement-provider@maaref.invalid"}',true);

do $provider_support$
declare v_case uuid;
begin
  v_case := public.create_provider_settlement_support_case(
    current_setting('test.provider_settlement_obligation_id')::uuid,
    'أحتاج مراجعة طريقة سداد المديونية.'
  );
  if v_case is null then raise exception 'TEST_FAILURE: support case was not created'; end if;
  perform set_config('test.provider_settlement_support_case_id',v_case::text,true);
  raise notice 'PASS: provider can open a support case linked to their own settlement';
end;
$provider_support$;

select set_config('request.jwt.claim.sub','c3000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"c3000000-0000-4000-8000-000000000002","role":"authenticated","email":"settlement-other@maaref.invalid"}',true);

do $authorization$
declare v_id uuid;
begin
  v_id := current_setting('test.provider_settlement_obligation_id')::uuid;
  begin
    perform public.create_provider_settlement_support_case(v_id,'محاولة وصول غير مصرح بها.');
    raise exception 'TEST_FAILURE: unrelated user opened a settlement support case';
  exception when insufficient_privilege then
    raise notice 'PASS: unrelated user cannot open a settlement support case';
  end;
end;
$authorization$;

do $finance_denied$
begin
  begin
    perform count(*) from public.admin_list_provider_settlement_obligations('all','all');
    raise exception 'TEST_FAILURE: unrelated user listed provider debts';
  exception when insufficient_privilege then
    raise notice 'PASS: unrelated user cannot list provider debts';
  end;
  begin
    perform public.admin_record_provider_settlement_payment(
      current_setting('test.provider_settlement_obligation_id')::uuid,1,'cash',null
    );
    raise exception 'TEST_FAILURE: unrelated user recorded a provider payment';
  exception when insufficient_privilege then
    raise notice 'PASS: unrelated user cannot record provider payments';
  end;
end;
$finance_denied$;

select set_config('request.jwt.claim.sub','c3000000-0000-4000-8000-000000000003',true);
select set_config('request.jwt.claims','{"sub":"c3000000-0000-4000-8000-000000000003","role":"authenticated","email":"settlement-owner@maaref.invalid"}',true);

do $payment$
declare v_id uuid; v_result jsonb; v_replay jsonb;
begin
  v_id := current_setting('test.provider_settlement_obligation_id')::uuid;
  v_result := public.admin_record_provider_settlement_payment(v_id,125.50,'bank_transfer','TEST-SETTLEMENT-001','c3000000-0000-4000-8000-000000000021');
  perform set_config('test.provider_settlement_payment_id',v_result->>'payment_id',true);
  v_replay := public.admin_record_provider_settlement_payment(v_id,125.50,'bank_transfer','TEST-SETTLEMENT-001','c3000000-0000-4000-8000-000000000021');
  if v_replay->>'payment_id'<>v_result->>'payment_id' or v_replay->>'idempotent_replay'<>'true' then
    raise exception 'TEST_FAILURE: repeated payment request was not idempotent: %',v_replay;
  end if;
  if v_result->>'status' <> 'paid' or (v_result->>'remaining_egp')::numeric <> 0 then
    raise exception 'TEST_FAILURE: full payment did not close the obligation: %',v_result;
  end if;
  if not exists(select 1 from public.admin_list_provider_settlement_obligations('all','all')
    where obligation_id=v_id and status='paid') then
    raise exception 'TEST_FAILURE: finance list does not show the paid obligation';
  end if;
  raise notice 'PASS: verified full payment closes the obligation and stops reminders';
end;
$payment$;

reset role;

do $linked_case_check$
begin
  if not exists(select 1 from public.support_cases
    where id=current_setting('test.provider_settlement_support_case_id')::uuid
      and requester_user_id='c3000000-0000-4000-8000-000000000001'
      and related_entity_type='provider_settlement_obligation'
      and related_entity_id=current_setting('test.provider_settlement_obligation_id')::uuid) then
    raise exception 'TEST_FAILURE: support case is not linked to the provider obligation';
  end if;
  raise notice 'PASS: support ticket retains its settlement reference';
  if not exists(select 1 from public.platform_admin_audit_log
    where action='provider_settlement_payment_recorded'
      and entity_type='provider_settlement_obligation'
      and entity_id=current_setting('test.provider_settlement_obligation_id')::uuid
      and details->>'payment_id'=current_setting('test.provider_settlement_payment_id')) then
    raise exception 'TEST_FAILURE: settlement payment audit record is missing';
  end if;
  if (select count(*) from public.platform_admin_audit_log
    where action='provider_settlement_payment_recorded'
      and entity_id=current_setting('test.provider_settlement_obligation_id')::uuid) <> 1 then
    raise exception 'TEST_FAILURE: idempotent retry duplicated the payment audit event';
  end if;
  raise notice 'PASS: payment receipt is written to the platform audit log';
end;
$linked_case_check$;


-- Exercise all four actual Thursday reminder slots using a fixed Cairo-local clock.
-- 2026-12-31 is Thursday; UTC timestamps below map to 11:02, 15:02, 19:02 and 23:02 in Cairo.
do $reminder_delivery$
declare
  v_obligation uuid;
  v_count integer;
  v_expected smallint;
  v_utc timestamptz;
begin
  v_obligation := private.register_provider_settlement_obligation(
    'test_verified_provider_debt_reminders',
    'c3000000-0000-4000-8000-000000000012',
    'professional',
    'c3000000-0000-4000-8000-000000000001',
    null,
    90.00,
    now()
  );

  for v_expected,v_utc in
    select x.n,x.at_utc from (values
      (1::smallint,timestamptz '2026-12-31 09:02:00+00'),
      (2::smallint,timestamptz '2026-12-31 13:02:00+00'),
      (3::smallint,timestamptz '2026-12-31 17:02:00+00'),
      (4::smallint,timestamptz '2026-12-31 21:02:00+00')
    ) as x(n,at_utc)
  loop
    perform private.process_provider_settlement_reminders(v_utc);
    select count(*) into v_count
    from public.provider_settlement_reminder_events e
    where e.obligation_id=v_obligation
      and e.recipient_user_id='c3000000-0000-4000-8000-000000000001'
      and e.reminder_date=date '2026-12-31'
      and e.reminder_number=v_expected;
    if v_count<>1 then
      raise exception 'TEST_FAILURE: expected exactly one reminder event for slot %, got %',v_expected,v_count;
    end if;
    select count(*) into v_count
    from public.maaref_notifications n
    where n.user_id='c3000000-0000-4000-8000-000000000001'
      and n.event_key='provider-settlement-reminder:'||v_obligation::text||':2026-12-31:'||v_expected::text
      and n.payload->>'action_type'='provider_settlement_support'
      and n.payload->>'action_label'='التواصل مع الدعم بشأن الدفع';
    if v_count<>1 then
      raise exception 'TEST_FAILURE: slot % did not create exactly one actionable in-app notification',v_expected;
    end if;
    -- Replaying the same worker slot must not duplicate either the event or notification.
    perform private.process_provider_settlement_reminders(v_utc);
    select count(*) into v_count from public.provider_settlement_reminder_events e
    where e.obligation_id=v_obligation and e.reminder_date=date '2026-12-31'
      and e.reminder_number=v_expected;
    if v_count<>1 then
      raise exception 'TEST_FAILURE: slot % was duplicated on worker retry',v_expected;
    end if;
  end loop;
  raise notice 'PASS: all four Thursday reminders queue once with the payment-support action';
end;
$reminder_delivery$;

do $schedule$
begin
  if not exists(select 1 from cron.job where jobname='maaref-provider-settlement-reminders-every-minute'
    and command ilike '%private.process_provider_settlement_reminders%') then
    raise exception 'TEST_FAILURE: weekly settlement reminder worker is not scheduled';
  end if;
  if (select count(*) from pg_constraint
      where conrelid='public.provider_settlement_reminder_events'::regclass
        and contype='u') < 1 then
    raise exception 'TEST_FAILURE: reminder idempotency constraint is missing';
  end if;
  if to_regclass('public.bus_driver_wallet_payments') is not null and not exists(
    select 1 from pg_trigger where tgname='bus_wallet_payment_sync_provider_settlement'
      and tgrelid='public.bus_driver_wallet_payments'::regclass and not tgisinternal
  ) then raise exception 'TEST_FAILURE: bus wallet receipts do not refresh settlement balances'; end if;
  raise notice 'PASS: scheduled worker and reminder idempotency constraint exist';
end;
$schedule$;


-- A verified payment must stop later reminders immediately; disputed, cancelled,
-- and not-due obligations must never enter the reminder queue.
do $stop_reminders$
declare
  v_due uuid;
  v_disputed uuid;
  v_cancelled uuid;
  v_not_due uuid;
  v_count integer;
  v_result jsonb;
begin
  v_due := private.register_provider_settlement_obligation(
    'test_stop_after_verified_payment',
    'c3000000-0000-4000-8000-000000000031',
    'professional','c3000000-0000-4000-8000-000000000001',null,80.00,now()
  );
  v_disputed := private.register_provider_settlement_obligation(
    'test_disputed_no_reminder',
    'c3000000-0000-4000-8000-000000000032',
    'professional','c3000000-0000-4000-8000-000000000001',null,40.00,now()
  );
  v_cancelled := private.register_provider_settlement_obligation(
    'test_cancelled_no_reminder',
    'c3000000-0000-4000-8000-000000000033',
    'professional','c3000000-0000-4000-8000-000000000001',null,30.00,now()
  );
  v_not_due := private.register_provider_settlement_obligation(
    'test_not_due_no_reminder',
    'c3000000-0000-4000-8000-000000000034',
    'professional','c3000000-0000-4000-8000-000000000001',null,20.00,now()
  );
  update public.provider_settlement_obligations set status='disputed' where id=v_disputed;
  update public.provider_settlement_obligations set status='cancelled' where id=v_cancelled;
  update public.provider_settlement_obligations set status='not_due' where id=v_not_due;

  -- Replaying the same trusted source must not silently reactivate excluded statuses.
  perform private.register_provider_settlement_obligation(
    'test_disputed_no_reminder','c3000000-0000-4000-8000-000000000032',
    'professional','c3000000-0000-4000-8000-000000000001',null,40.00,now()
  );
  perform private.register_provider_settlement_obligation(
    'test_cancelled_no_reminder','c3000000-0000-4000-8000-000000000033',
    'professional','c3000000-0000-4000-8000-000000000001',null,30.00,now()
  );
  perform private.register_provider_settlement_obligation(
    'test_not_due_no_reminder','c3000000-0000-4000-8000-000000000034',
    'professional','c3000000-0000-4000-8000-000000000001',null,20.00,now()
  );
  if (select status from public.provider_settlement_obligations where id=v_disputed)<>'disputed'
     or (select status from public.provider_settlement_obligations where id=v_cancelled)<>'cancelled'
     or (select status from public.provider_settlement_obligations where id=v_not_due)<>'not_due' then
    raise exception 'TEST_FAILURE: source re-sync reactivated a disputed, cancelled, or not-due obligation';
  end if;

  perform private.process_provider_settlement_reminders(timestamptz '2026-12-31 09:02:00+00');
  select count(*) into v_count from public.provider_settlement_reminder_events
    where obligation_id=v_due and reminder_date=date '2026-12-31' and reminder_number=1;
  if v_count<>1 then raise exception 'TEST_FAILURE: due obligation did not receive its first reminder'; end if;

  v_result := public.admin_record_provider_settlement_payment(
    v_due,80.00,'cash','TEST-STOP-REMINDERS-001','c3000000-0000-4000-8000-000000000041'
  );
  if v_result->>'status'<>'paid' then
    raise exception 'TEST_FAILURE: verified payment did not mark obligation paid: %',v_result;
  end if;

  perform private.process_provider_settlement_reminders(timestamptz '2026-12-31 13:02:00+00');
  select count(*) into v_count from public.provider_settlement_reminder_events
    where obligation_id=v_due and reminder_date=date '2026-12-31';
  if v_count<>1 then
    raise exception 'TEST_FAILURE: later reminder was queued after full payment';
  end if;

  select count(*) into v_count from public.provider_settlement_reminder_events
    where obligation_id in (v_disputed,v_cancelled,v_not_due)
      and reminder_date=date '2026-12-31';
  if v_count<>0 then
    raise exception 'TEST_FAILURE: disputed, cancelled, or not-due obligation was reminded';
  end if;
  raise notice 'PASS: full payment stops same-day reminders; disputed/cancelled/not-due obligations are excluded';
end;
$stop_reminders$;

rollback;
