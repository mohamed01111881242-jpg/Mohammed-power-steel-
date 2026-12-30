-- Catalog-level regression checks for staff/support authorization hardening.
-- Run after the candidate migration in disposable Supabase/PostgreSQL CI.
do $test$
declare
  v_def text;
  v_config text[];
begin
  select pg_get_functiondef(p.oid), p.proconfig
    into v_def, v_config
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.proname = 'support_list_agents'
    and pg_get_function_identity_arguments(p.oid) = '';

  if v_def is null then
    raise exception 'support_list_agents() is missing';
  end if;
  if position('lower(u.email)' in lower(v_def)) > 0
     or position('@gmail.com' in lower(v_def)) > 0 then
    raise exception 'support_list_agents() still contains an email-bound owner predicate';
  end if;
  if position('public.platform_admins' in v_def) = 0 then
    raise exception 'support_list_agents() must derive owner identity from platform_admins';
  end if;
  if not coalesce(array_to_string(v_config, ',') like '%search_path=""%', false) then
    raise exception 'support_list_agents() must use an empty search_path';
  end if;
  if not has_function_privilege('authenticated', 'public.support_list_agents()', 'EXECUTE')
     or has_function_privilege('anon', 'public.support_list_agents()', 'EXECUTE') then
    raise exception 'support_list_agents() execute grants are incorrect';
  end if;

  select pg_get_functiondef(p.oid), p.proconfig
    into v_def, v_config
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.proname = 'admin_set_platform_staff'
    and pg_get_function_identity_arguments(p.oid) = 'p_user_id uuid, p_permissions text[], p_is_active boolean';

  if v_def is null then
    raise exception 'admin_set_platform_staff(uuid,text[],boolean) is missing';
  end if;
  if not coalesce(array_to_string(v_config, ',') like '%search_path=""%', false) then
    raise exception 'admin_set_platform_staff() must use an empty search_path';
  end if;
  if position('private.is_platform_admin()' in v_def) = 0
     or position('public.platform_admins' in v_def) = 0
     or position('public.platform_admin_audit_log' in v_def) = 0 then
    raise exception 'admin_set_platform_staff() is missing owner guard or audit write';
  end if;
  if not has_function_privilege('authenticated', 'public.admin_set_platform_staff(uuid,text[],boolean)', 'EXECUTE')
     or has_function_privilege('anon', 'public.admin_set_platform_staff(uuid,text[],boolean)', 'EXECUTE') then
    raise exception 'admin_set_platform_staff() execute grants are incorrect';
  end if;
end;
$test$;
