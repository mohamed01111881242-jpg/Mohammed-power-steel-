-- Regression test for fail-closed platform feature controls.
-- Runs only after the complete disposable migration replay; no data survives.
begin;

do $feature_schema$
declare
  v_default text;
  v_insert_check text;
  v_update_using text;
  v_update_check text;
begin
  select column_default into v_default
  from information_schema.columns
  where table_schema = 'public'
    and table_name = 'platform_feature_controls'
    and column_name = 'enabled';

  if coalesce(v_default, '') not like '%false%' then
    raise exception 'TEST_FAILURE: platform_feature_controls.enabled default is not false (got %)', v_default;
  end if;

  if not public.platform_feature_is_enabled('delivery_orders')
     or not public.platform_feature_is_enabled('marketplace_requests')
     or not public.platform_feature_is_enabled('bus_service')
     or not public.platform_feature_is_enabled('city_requests') then
    raise exception 'TEST_FAILURE: a seeded production feature key is unexpectedly disabled';
  end if;

  if public.platform_feature_is_enabled('feature_key_that_does_not_exist')
     or public.platform_feature_is_enabled(null) then
    raise exception 'TEST_FAILURE: unknown or NULL feature key did not fail closed';
  end if;

  select pg_get_expr(polwithcheck, polrelid)
  into v_insert_check
  from pg_policy
  where polrelid = 'public.service_requests'::regclass
    and polname = 'request_insert_member'
    and polcmd = 'a';

  if v_insert_check is null
     or position('platform_feature_is_enabled' in v_insert_check) = 0
     or position('delivery_orders' in v_insert_check) = 0
     or position('marketplace_requests' in v_insert_check) = 0 then
    raise exception 'TEST_FAILURE: service request INSERT policy is not enforcing the expected feature gates';
  end if;

  select pg_get_expr(polqual, polrelid), pg_get_expr(polwithcheck, polrelid)
  into v_update_using, v_update_check
  from pg_policy
  where polrelid = 'public.service_requests'::regclass
    and polname = 'request_update_member_admin'
    and polcmd = 'w';

  if v_update_using is null or v_update_check is null
     or position('has_org_role' in v_update_using) = 0
     or position('has_org_role' in v_update_check) = 0 then
    raise exception 'TEST_FAILURE: service request UPDATE role guard is missing';
  end if;
end;
$feature_schema$;

-- A newly introduced feature key must remain disabled unless explicitly enabled.
insert into public.platform_feature_controls (feature_key, message)
values ('feature_default_regression', 'Disposable regression test');

do $feature_default$
begin
  if public.platform_feature_is_enabled('feature_default_regression') then
    raise exception 'TEST_FAILURE: newly inserted feature key defaulted to enabled';
  end if;
end;
$feature_default$;

-- Maintenance mode must block all other feature keys, including unknown ones.
update public.platform_feature_controls
set enabled = true
where feature_key = 'maintenance_mode';

do $maintenance_on$
begin
  if not public.platform_feature_is_enabled('maintenance_mode') then
    raise exception 'TEST_FAILURE: maintenance_mode did not turn on';
  end if;

  if public.platform_feature_is_enabled('delivery_orders')
     or public.platform_feature_is_enabled('marketplace_requests')
     or public.platform_feature_is_enabled('bus_service')
     or public.platform_feature_is_enabled('city_requests')
     or public.platform_feature_is_enabled('feature_default_regression')
     or public.platform_feature_is_enabled('unknown_during_maintenance') then
    raise exception 'TEST_FAILURE: maintenance mode did not block every other feature';
  end if;
end;
$maintenance_on$;

update public.platform_feature_controls
set enabled = false
where feature_key = 'maintenance_mode';

do $maintenance_off$
begin
  if public.platform_feature_is_enabled('delivery_orders') = false
     or public.platform_feature_is_enabled('marketplace_requests') = false
     or public.platform_feature_is_enabled('bus_service') = false
     or public.platform_feature_is_enabled('city_requests') = false then
    raise exception 'TEST_FAILURE: disabling maintenance did not restore seeded feature states';
  end if;
end;
$maintenance_off$;

rollback;
