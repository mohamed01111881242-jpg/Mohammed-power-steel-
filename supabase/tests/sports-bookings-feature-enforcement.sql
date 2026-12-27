-- Catalog-level regression checks after the disposable full migration replay.
begin;

do $test$
declare
  v_definition text;
  v_policy_count integer;
begin
  if public.platform_feature_is_enabled('sports_bookings') then
    raise exception 'TEST_FAILURE: sports_bookings must start disabled';
  end if;

  if not exists (
    select 1 from pg_trigger t
    join pg_class c on c.oid=t.tgrelid
    join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public' and c.relname='sports_bookings'
      and t.tgname='sports_booking_feature_gate' and not t.tgisinternal
  ) then
    raise exception 'TEST_FAILURE: booking insert feature trigger is missing';
  end if;

  select pg_get_functiondef('public.sports_get_court_availability(uuid,date)'::regprocedure)
    into v_definition;
  if position('platform_feature_is_enabled' in v_definition)=0
     or position('sports_bookings' in v_definition)=0 then
    raise exception 'TEST_FAILURE: availability RPC is not feature-gated';
  end if;

  select count(*) into v_policy_count
  from pg_policies
  where schemaname='public'
    and tablename in ('sports_facilities','sports_courts','sports_court_hours','sports_court_pricing','sports_court_blackouts')
    and policyname like '%_feature_%';
  if v_policy_count <> 15 then
    raise exception 'TEST_FAILURE: expected 15 command-specific feature policies, got %',v_policy_count;
  end if;

  if not has_function_privilege('authenticated','public.sports_list_my_bookings()','EXECUTE')
    or not has_function_privilege('authenticated','public.sports_customer_cancel_booking(uuid,text)','EXECUTE')
    or not has_function_privilege('authenticated','public.sports_owner_update_booking(uuid,text,text)','EXECUTE')
    or not has_function_privilege('authenticated','public.sports_admin_set_facility_approval(uuid,boolean)','EXECUTE') then
    raise exception 'TEST_FAILURE: existing booking lifecycle/admin RPC grants must remain available';
  end if;
end;
$test$;

-- Prove the feature function honors an explicit enable and can be rolled back.
update public.platform_feature_controls set enabled=true where feature_key='sports_bookings';
do $enabled$
begin
  if not public.platform_feature_is_enabled('sports_bookings') then
    raise exception 'TEST_FAILURE: explicit feature enable was not respected';
  end if;
end;
$enabled$;
rollback;
