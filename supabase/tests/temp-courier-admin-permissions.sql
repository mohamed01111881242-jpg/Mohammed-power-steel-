-- Disposable CI contract test for temporary-courier delegated admin RPCs.
-- Verifies exact permission boundaries, hardened execution, and settlement lock order.
do $test$
declare
  v_name text;
  v_oid oid;
  v_def text;
  v_finance_check integer;
  v_settlement_lock integer;
begin
  foreach v_name in array array[
    'admin_list_temp_courier_bookings',
    'admin_list_temp_courier_incidents',
    'admin_resolve_temp_courier_incident'
  ] loop
    select p.oid into v_oid
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname=v_name;

    if v_oid is null then
      raise exception 'TEST_FAILURE: missing RPC %',v_name;
    end if;
    if not (select prosecdef from pg_proc where oid=v_oid) then
      raise exception 'TEST_FAILURE: % must remain SECURITY DEFINER',v_name;
    end if;
    if not coalesce((select proconfig @> array['search_path=""'] from pg_proc where oid=v_oid),false) then
      raise exception 'TEST_FAILURE: % must pin an empty search_path',v_name;
    end if;
    if not has_function_privilege('authenticated',v_oid,'EXECUTE')
       or has_function_privilege('anon',v_oid,'EXECUTE')
       or exists (
         select 1
         from pg_proc p,
              lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) acl
         where p.oid=v_oid and acl.grantee=0 and acl.privilege_type='EXECUTE'
       ) then
      raise exception 'TEST_FAILURE: % ACL must allow authenticated only, never anon/PUBLIC',v_name;
    end if;
    v_def:=pg_get_functiondef(v_oid);
    if position('private.has_platform_permission' in v_def)=0 then
      raise exception 'TEST_FAILURE: % is missing delegated permission authorization',v_name;
    end if;
    if position('mohamed01111881242@gmail.com' in v_def)>0 then
      raise exception 'TEST_FAILURE: % still contains the hard-coded owner email',v_name;
    end if;
  end loop;

  select pg_get_functiondef(p.oid) into v_def
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname='admin_list_temp_courier_bookings';
  if position('private.has_platform_permission(''couriers.read'')' in v_def)=0 then
    raise exception 'TEST_FAILURE: booking list must require couriers.read';
  end if;

  select pg_get_functiondef(p.oid) into v_def
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname='admin_list_temp_courier_incidents';
  if position('private.has_platform_permission(''safety.read'')' in v_def)=0 then
    raise exception 'TEST_FAILURE: incident list must require safety.read';
  end if;

  select pg_get_functiondef(p.oid) into v_def
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname='admin_resolve_temp_courier_incident';
  if position('private.has_platform_permission(''safety.manage'')' in v_def)=0 then
    raise exception 'TEST_FAILURE: incident resolution must require safety.manage';
  end if;
  v_settlement_lock:=position('order by s.id' in v_def);
  v_finance_check:=position('private.has_platform_permission(''finance.manage'')' in v_def);
  if v_settlement_lock=0 or v_finance_check=0 or v_settlement_lock>v_finance_check then
    raise exception 'TEST_FAILURE: settlement rows must be locked in stable order before finance.manage check';
  end if;
  if position('for update' in v_def)=0 then
    raise exception 'TEST_FAILURE: incident resolution lost row locking';
  end if;
  raise notice 'PASS: temporary-courier admin RPC permissions, ACLs, search_path, and finance lock order';
end
$test$;
