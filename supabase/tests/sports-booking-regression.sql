\set ON_ERROR_STOP on
-- Compile and exercise the booking RPCs against a disposable PostgreSQL instance.
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
select set_config('request.jwt.claims','{"role":"authenticated"}',false);
set role authenticated;

select public.booking_owner_register_provider(
 '20000000-0000-4000-8000-000000000001','sports_venue','Africa/Cairo',
 '{"customer_cancel_cutoff_minutes":0}'::jsonb
) as provider_id \gset

select public.booking_owner_save_resource(
 :'provider_id',null,'ملعب الاختبار','football_pitch',1,30,0,'{}'::jsonb,false
) as resource_id \gset

select public.booking_owner_save_hours(:'resource_id',0::smallint,'00:00','23:59',false);
select public.booking_owner_save_hours(:'resource_id',1::smallint,'00:00','23:59',false);
select public.booking_owner_save_hours(:'resource_id',2::smallint,'00:00','23:59',false);
select public.booking_owner_save_hours(:'resource_id',3::smallint,'00:00','23:59',false);
select public.booking_owner_save_hours(:'resource_id',4::smallint,'00:00','23:59',false);
select public.booking_owner_save_hours(:'resource_id',5::smallint,'00:00','23:59',false);
select public.booking_owner_save_hours(:'resource_id',6::smallint,'00:00','23:59',false);
select public.booking_owner_save_price_rule(:'resource_id',null,null::smallint,'00:00','23:59',600,30,180,0);
select public.booking_owner_save_resource(
 :'provider_id',:'resource_id','ملعب الاختبار','football_pitch',1,30,0,'{}'::jsonb,true
);
select public.booking_owner_set_provider_status(:'provider_id','active');

\echo SPORTS_BOOKING_RESOURCE_ID=:'resource_id'
reset role;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
set role authenticated;

-- A future booking on a deterministic weekday; all seven weekdays are open.
select public.booking_create_reservation(
 :'resource_id',
 (date_trunc('day',now() at time zone 'Africa/Cairo') + interval '2 days 10 hours') at time zone 'Africa/Cairo',
 (date_trunc('day',now() at time zone 'Africa/Cairo') + interval '2 days 11 hours') at time zone 'Africa/Cairo',
 '30000000-0000-4000-8000-000000000001'
) as first_booking \gset

select public.booking_create_reservation(
 :'resource_id',
 (date_trunc('day',now() at time zone 'Africa/Cairo') + interval '2 days 10 hours') at time zone 'Africa/Cairo',
 (date_trunc('day',now() at time zone 'Africa/Cairo') + interval '2 days 11 hours') at time zone 'Africa/Cairo',
 '30000000-0000-4000-8000-000000000001'
) as replay_booking \gset

select case when (:'replay_booking'::jsonb->>'replayed')::boolean then 1 else 1/0 end;
select case when (:'first_booking'::jsonb->>'reservation_id')=(:'replay_booking'::jsonb->>'reservation_id') then 1 else 1/0 end;

-- Reusing an idempotency key with a changed interval must fail closed.
select set_config('test.booking_resource_id', :'resource_id', false);
do $test$
begin
  perform public.booking_create_reservation(
    current_setting('test.booking_resource_id')::uuid,
    (date_trunc('day',now() at time zone 'Africa/Cairo') + interval '2 days 11 hours') at time zone 'Africa/Cairo',
    (date_trunc('day',now() at time zone 'Africa/Cairo') + interval '2 days 12 hours') at time zone 'Africa/Cairo',
    '30000000-0000-4000-8000-000000000001'
  );
  raise exception 'Expected idempotency payload mismatch to fail';
exception when others then
  if sqlerrm not like '%different payload%' then raise; end if;
end $test$;

select public.booking_list_available_slots(
 :'resource_id',
 (now() at time zone 'Africa/Cairo')::date + 2
);

-- A customer may book but must not register or administer a provider.
do $customer_acl$
declare
  v_denied boolean := false;
begin
  begin
    perform public.booking_owner_register_provider(
      '20000000-0000-4000-8000-000000000001',
      'sports_venue','Africa/Cairo',
      '{"customer_cancel_cutoff_minutes":0}'::jsonb
    );
  exception when insufficient_privilege then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'Customer unexpectedly received venue administration access';
  end if;
end $customer_acl$;
reset role;

-- Verify least-privilege grants independently of the current test role.
do $acl$
begin
  if has_function_privilege('anon','public.booking_create_reservation(uuid,timestamptz,timestamptz,uuid)','EXECUTE') then
    raise exception 'anon must not execute reservation creation';
  end if;
  if has_function_privilege('anon','public.booking_owner_register_provider(uuid,text,text,jsonb)','EXECUTE') then
    raise exception 'anon must not execute provider administration';
  end if;
  if has_table_privilege('anon','public.booking_reservations','SELECT') then
    raise exception 'anon must not read private reservations';
  end if;
  if has_table_privilege('authenticated','public.booking_reservations','INSERT') then
    raise exception 'authenticated users must not insert reservations directly';
  end if;
  if not has_column_privilege('anon','public.booking_resources','resource_name','SELECT') then
    raise exception 'anon should retain access to the safe public resource name';
  end if;
end $acl$;
