\set ON_ERROR_STOP on
begin;

do $test$
declare
  v_signature regprocedure;
  v_definition text;
begin
  if to_regprocedure('public.marsool_register_courier(jsonb,jsonb)') is null
     or to_regprocedure('public.marsool_get_courier_profile()') is null
     or to_regprocedure('public.marsool_set_presence(boolean,numeric,numeric)') is null then
    raise exception 'Marsool freelance onboarding/presence RPC set is incomplete';
  end if;

  if has_function_privilege('anon',
       'public.marsool_register_courier(jsonb,jsonb)', 'EXECUTE')
     or has_function_privilege('anon',
       'public.marsool_get_courier_profile()', 'EXECUTE')
     or has_function_privilege('anon',
       'public.marsool_set_presence(boolean,numeric,numeric)', 'EXECUTE') then
    raise exception 'Anonymous execution must be denied for Marsool courier RPCs';
  end if;

  if not has_function_privilege('authenticated',
       'public.marsool_register_courier(jsonb,jsonb)', 'EXECUTE')
     or not has_function_privilege('authenticated',
       'public.marsool_get_courier_profile()', 'EXECUTE')
     or not has_function_privilege('authenticated',
       'public.marsool_set_presence(boolean,numeric,numeric)', 'EXECUTE') then
    raise exception 'Authenticated execution grants are missing';
  end if;

  select pg_get_functiondef('public.marsool_register_courier(jsonb,jsonb)'::regprocedure)
    into v_definition;
  if position('platform_courier_profiles' in v_definition) > 0
     or position('delivery_courier_profiles' in v_definition) > 0
     or position('platform_courier_presence' in v_definition) > 0
     or position('delivery_courier_presence' in v_definition) > 0 then
    raise exception 'Marsool registration must not touch legacy courier lanes';
  end if;

  select pg_get_functiondef('public.marsool_set_presence(boolean,numeric,numeric)'::regprocedure)
    into v_definition;
  if position('approval_status' in v_definition) = 0
     or position('courier_kind' in v_definition) = 0
     or position('account_status' in v_definition) = 0 then
    raise exception 'Presence RPC must enforce approved active freelance profile';
  end if;
  if position('platform_courier_presence' in v_definition) > 0
     or position('delivery_courier_presence' in v_definition) > 0 then
    raise exception 'Marsool presence must not write legacy presence tables';
  end if;

  if has_table_privilege('authenticated','public.marsool_courier_profiles','INSERT')
     or has_table_privilege('authenticated','public.marsool_courier_profiles','UPDATE')
     or has_table_privilege('authenticated','public.marsool_presence','INSERT')
     or has_table_privilege('authenticated','public.marsool_presence','UPDATE') then
    raise exception 'Direct client writes must remain revoked; use scoped RPCs only';
  end if;
end
$test$;

rollback;
