-- Run after full disposable migration replay and the sports core migration.
begin;

do $test$
begin
  if public.platform_feature_is_enabled('sports_bookings') then
    raise exception 'TEST_FAILURE: sports_bookings must start disabled';
  end if;
  if exists (select 1 from public.sports_get_court_availability(
      (select id from public.sports_courts limit 1), current_date)) then
    raise exception 'TEST_FAILURE: availability must be empty while sports is disabled';
  end if;
end;
$test$;

-- Enabling the feature restores availability (when fixtures exist).
update public.platform_feature_controls set enabled=true where feature_key='sports_bookings';
do $test_enabled$
begin
  if not public.platform_feature_is_enabled('sports_bookings') then
    raise exception 'TEST_FAILURE: explicit enable should be honored';
  end if;
end;
$test_enabled$;

-- Disabling it again must not affect existing booking lifecycle RPCs; this
-- test asserts grants remain present rather than fabricating customer rows.
update public.platform_feature_controls set enabled=false where feature_key='sports_bookings';
do $grants$
begin
  if not has_function_privilege('authenticated','public.sports_list_my_bookings()','EXECUTE')
    or not has_function_privilege('authenticated','public.sports_customer_cancel_booking(uuid,text)','EXECUTE')
    or not has_function_privilege('authenticated','public.sports_owner_update_booking(uuid,text,text)','EXECUTE') then
    raise exception 'TEST_FAILURE: existing booking lifecycle RPC grants must remain available';
  end if;
end;
$grants$;
rollback;
