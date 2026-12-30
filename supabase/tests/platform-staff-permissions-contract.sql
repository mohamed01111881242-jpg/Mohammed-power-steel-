-- Read-only catalog contract for delegated platform staff authorization.
-- Runs after the complete disposable migration replay; no application rows are changed.
begin;

do $platform_staff_contract$
declare
  v_staff_rls boolean;
  v_constraint text;
  v_set_definer boolean;
  v_list_definer boolean;
  v_probe_definer boolean;
  v_helper_definer boolean;
  v_probe_definition text;
begin
  select c.relrowsecurity
    into v_staff_rls
  from pg_class c
  join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='public' and c.relname='platform_admin_staff';

  if coalesce(v_staff_rls,false)=false then
    raise exception 'TEST_FAILURE: platform_admin_staff RLS is not enabled';
  end if;

  if has_table_privilege('anon','public.platform_admin_staff','SELECT')
     or has_table_privilege('authenticated','public.platform_admin_staff','SELECT')
     or has_table_privilege('anon','public.platform_admin_staff','INSERT')
     or has_table_privilege('authenticated','public.platform_admin_staff','INSERT')
     or has_table_privilege('anon','public.platform_admin_staff','UPDATE')
     or has_table_privilege('authenticated','public.platform_admin_staff','UPDATE') then
    raise exception 'TEST_FAILURE: direct anon/authenticated access to platform_admin_staff is granted';
  end if;

  select pg_get_constraintdef(oid)
    into v_constraint
  from pg_constraint
  where conrelid='public.platform_admin_staff'::regclass
    and conname='platform_admin_staff_permissions_allowed'
    and contype='c';

  if v_constraint is null then
    raise exception 'TEST_FAILURE: platform staff permission allowlist constraint is missing';
  end if;

  if position('users.read' in v_constraint)=0
     or position('finance.read' in v_constraint)=0
     or position('delivery.manage' in v_constraint)=0
     or position('settings.read' in v_constraint)=0 then
    raise exception 'TEST_FAILURE: core supported permissions are missing from the table allowlist';
  end if;

  if position('couriers.read' in v_constraint)>0
     or position('transport.read' in v_constraint)>0
     or position('city.read' in v_constraint)>0
     or position('support.read' in v_constraint)>0
     or position('safety.read' in v_constraint)>0 then
    raise exception 'TEST_FAILURE: a not-yet-integrated permission was added to the table allowlist';
  end if;

  select p.prosecdef into v_set_definer
  from pg_proc p where p.oid='public.admin_set_platform_staff(uuid,text[],boolean)'::regprocedure;
  select p.prosecdef into v_list_definer
  from pg_proc p where p.oid='public.admin_list_platform_staff()'::regprocedure;
  select p.prosecdef, pg_get_functiondef(p.oid)
    into v_probe_definer, v_probe_definition
  from pg_proc p where p.oid='public.admin_check_platform_permission(text)'::regprocedure;
  select p.prosecdef into v_helper_definer
  from pg_proc p where p.oid='private.has_platform_permission(text)'::regprocedure;

  if not coalesce(v_set_definer,false) or not coalesce(v_list_definer,false) then
    raise exception 'TEST_FAILURE: owner-only staff management RPCs must remain SECURITY DEFINER';
  end if;

  if coalesce(v_probe_definer,true) then
    raise exception 'TEST_FAILURE: public permission probe must remain SECURITY INVOKER';
  end if;

  if not coalesce(v_helper_definer,false)
     or position('private.has_platform_permission' in coalesce(v_probe_definition,''))=0 then
    raise exception 'TEST_FAILURE: permission probe is not delegating to the private authorization helper';
  end if;

  if has_function_privilege('anon','public.admin_set_platform_staff(uuid,text[],boolean)','EXECUTE')
     or has_function_privilege('anon','public.admin_list_platform_staff()','EXECUTE')
     or has_function_privilege('anon','public.admin_check_platform_permission(text)','EXECUTE')
     or not has_function_privilege('authenticated','public.admin_set_platform_staff(uuid,text[],boolean)','EXECUTE')
     or not has_function_privilege('authenticated','public.admin_list_platform_staff()','EXECUTE')
     or not has_function_privilege('authenticated','public.admin_check_platform_permission(text)','EXECUTE') then
    raise exception 'TEST_FAILURE: staff RPC execute grants do not match the authenticated-only contract';
  end if;
end;
$platform_staff_contract$;

rollback;
