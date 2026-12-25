create or replace function pg_temp.assert_booking_test(p_ok boolean,p_message text)
returns void language plpgsql as $$
begin
  if not coalesce(p_ok,false) then
    raise exception 'Booking regression failed: %',p_message;
  end if;
end;
$$;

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

select public.booking_owner_save_exception(
 :'resource_id',
 (now() at time zone 'Africa/Cairo')::date + 3,
 true,null,null,'fixture maintenance closure'
);
select jsonb_pretty(public.booking_list_available_slots(
 :'resource_id',(now() at time zone 'Africa/Cairo')::date + 3
)) as closed_day_availability;
select pg_temp.assert_booking_test(jsonb_array_length(public.booking_list_available_slots(
 :'resource_id',(now() at time zone 'Africa/Cairo')::date + 3)->'slots')=0,'full-day closure returns no slots');

select public.booking_owner_save_exception(
 :'resource_id',
 (now() at time zone 'Africa/Cairo')::date + 4,
 false,'12:00','14:00','fixture special hours'
);
select pg_temp.assert_booking_test(jsonb_array_length(public.booking_list_available_slots(
 :'resource_id',(now() at time zone 'Africa/Cairo')::date + 4)->'slots')=4,'exception hours return four half-hour slots');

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

select pg_temp.assert_booking_test((:'replay_booking'::jsonb->>'replayed')::boolean,'same idempotency key replays');
select pg_temp.assert_booking_test((:'first_booking'::jsonb->>'reservation_id')=(:'replay_booking'::jsonb->>'reservation_id'),'replay returns same reservation');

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

select set_config('test.booking_reservation_id', (:'first_booking'::jsonb->>'reservation_id'), false);
select set_config('test.booking_resource_id', :'resource_id', false);

-- A customer without organization membership cannot administer or inspect another tenant's bookings.
do $customer_acl$
declare
  v_denied boolean := false;
  v_reservation_id uuid := current_setting('test.booking_reservation_id')::uuid;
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
    raise exception 'Customer unexpectedly received provider registration access';
  end if;

  v_denied := false;
  begin
    perform public.booking_owner_decide(v_reservation_id,'confirm','customer_escalation_attempt');
  exception when insufficient_privilege then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'Customer unexpectedly received owner decision access';
  end if;

  v_denied := false;
  begin
    perform public.booking_owner_save_exception(
      current_setting('test.booking_resource_id')::uuid,(now() at time zone 'Africa/Cairo')::date + 5,
      true,null,null,'unauthorized customer edit'
    );
  exception when insufficient_privilege then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'Customer unexpectedly edited venue operating exceptions';
  end if;
end $customer_acl$;

reset role;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000005',false);
select set_config('request.jwt.claims','{"role":"authenticated"}',false);
set role authenticated;
do $tenant_isolation$
declare
  v_visible integer;
  v_reservation_id uuid := current_setting('test.booking_reservation_id',true)::uuid;
  v_denied boolean := false;
begin
  select count(*) into v_visible
  from public.booking_reservations
  where id=v_reservation_id;
  if v_visible<>0 then
    raise exception 'Unrelated tenant owner can read another venue reservation';
  end if;

  begin
    perform public.booking_owner_decide(v_reservation_id,'confirm','cross_tenant_attempt');
  exception when insufficient_privilege then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'Unrelated tenant owner unexpectedly decided another venue reservation';
  end if;
end $tenant_isolation$;
reset role;

-- Customer and cross-tenant ACL checks completed.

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


-- Exercise the full reservation lifecycle and the transactional notification outbox.
select set_config('test.booking_reservation_id', (:'first_booking'::jsonb->>'reservation_id'), false);
reset role;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
select set_config('request.jwt.claims','{"role":"authenticated"}',false);
set role authenticated;
select public.booking_owner_decide(
  current_setting('test.booking_reservation_id')::uuid,'confirm','fixture_owner_confirmation'
);
reset role;

-- A confirmed reservation must disappear from public availability.
select pg_temp.assert_booking_test(
  not exists (
    select 1
    from jsonb_array_elements(public.booking_list_available_slots(
      current_setting('test.booking_resource_id')::uuid,
      (now() at time zone 'Africa/Cairo')::date + 2
    )->'slots') slot
    where (slot->>'starts_at')::timestamptz =
      ((date_trunc('day',now() at time zone 'Africa/Cairo') + interval '2 days 10 hours') at time zone 'Africa/Cairo')
  ),
  'confirmed reservation remained visible as an available slot'
);
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
set role authenticated;
select public.booking_customer_cancel(current_setting('test.booking_reservation_id')::uuid);
reset role;

-- A valid customer cancellation must reopen the exact slot in public availability.
select pg_temp.assert_booking_test(
  exists (
    select 1
    from jsonb_array_elements(public.booking_list_available_slots(
      current_setting('test.booking_resource_id')::uuid,
      (now() at time zone 'Africa/Cairo')::date + 2
    )->'slots') slot
    where (slot->>'starts_at')::timestamptz =
      ((date_trunc('day',now() at time zone 'Africa/Cairo') + interval '2 days 10 hours') at time zone 'Africa/Cairo')
  ),
  'cancelled reservation did not reopen its availability slot'
);

-- The created, confirmed, and cancelled events each enqueue one customer and one
-- organization notification. The outbox is service-role-only and lease protected.
select set_config('request.jwt.claims','{"role":"service_role"}',false);
set role service_role;
create temporary table claimed_booking_notifications as
select * from public.booking_claim_notification_outbox(20);
select pg_temp.assert_booking_test((select count(*) from claimed_booking_notifications)=6,'six lifecycle notifications are claimable');

do $outbox_lease$
declare
  v_first public.booking_notification_outbox;
  v_row public.booking_notification_outbox;
  v_result jsonb;
  v_finished integer := 0;
begin
  select * into v_first from claimed_booking_notifications order by created_at,id limit 1;
  begin
    perform public.booking_finish_notification_outbox(
      v_first.id,gen_random_uuid(),true,null
    );
    raise exception 'Stale outbox lease token was unexpectedly accepted';
  exception when sqlstate '40001' then
    null;
  end;
  for v_row in select * from claimed_booking_notifications order by created_at,id loop
    v_result := public.booking_finish_notification_outbox(
      v_row.id,v_row.lease_token,true,null
    );
    if v_result->>'status' <> 'delivered' then
      raise exception 'Outbox item % did not reach delivered state',v_row.id;
    end if;
    v_finished := v_finished+1;
  end loop;
  if v_finished<>6 then raise exception 'Expected six notification deliveries'; end if;
end $outbox_lease$;
reset role;
