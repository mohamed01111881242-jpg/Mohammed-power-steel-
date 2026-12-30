-- Catalog and behavioral regression checks for staff/support authorization.
-- Run only after the candidate migration in disposable Supabase/PostgreSQL CI.
do $test$
declare
  v_def text;
  v_config text[];
  v_denied boolean;
  v_owner constant uuid := '00000000-0000-0000-0000-000000000001';
  v_staff constant uuid := '00000000-0000-0000-0000-000000000002';
  v_outsider constant uuid := '00000000-0000-0000-0000-000000000003';
begin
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
  if position('support.read' in v_def) = 0 or position('support.manage' in v_def) = 0
     or position('transport.read' in v_def) > 0 or position('city.read' in v_def) > 0
     or position('safety.read' in v_def) > 0 or position('couriers.read' in v_def) > 0 then
    raise exception 'staff permission allowlist does not match the active table constraint';
  end if;
  if not has_function_privilege('authenticated', 'public.admin_set_platform_staff(uuid,text[],boolean)', 'EXECUTE')
     or has_function_privilege('anon', 'public.admin_set_platform_staff(uuid,text[],boolean)', 'EXECUTE') then
    raise exception 'admin_set_platform_staff() execute grants are incorrect';
  end if;

  insert into auth.users(id,email) values
    (v_owner,'owner@example.invalid'),
    (v_staff,'staff@example.invalid'),
    (v_outsider,'outsider@example.invalid')
  on conflict (id) do nothing;
  insert into public.platform_admins(user_id) values(v_owner)
  on conflict (user_id) do nothing;

  perform set_config('request.jwt.claim.sub',v_owner::text,true);
  perform public.admin_set_platform_staff(v_staff,array['support.read']::text[],true);
  if not exists (
    select 1 from public.platform_admin_staff
    where user_id=v_staff and is_active and permissions=array['support.read']::text[]
  ) then
    raise exception 'platform owner could not create scoped support staff';
  end if;
  if not exists (
    select 1 from public.platform_admin_audit_log
    where actor_user_id=v_owner and entity_id=v_staff and action='platform_staff_upsert'
  ) then
    raise exception 'staff permission change was not audited';
  end if;

  v_denied := false;
  perform set_config('request.jwt.claim.sub',v_outsider::text,true);
  begin
    perform public.admin_set_platform_staff(v_staff,array['support.manage']::text[],true);
  exception when insufficient_privilege then
    v_denied := true;
  end;
  if not v_denied then raise exception 'non-owner unexpectedly changed staff permissions'; end if;

  v_denied := false;
  perform set_config('request.jwt.claim.sub',v_owner::text,true);
  begin
    perform public.admin_set_platform_staff(v_owner,array['support.manage']::text[],true);
  exception when insufficient_privilege then
    v_denied := true;
  end;
  if not v_denied then raise exception 'platform owner account was unexpectedly manageable as staff'; end if;

  v_denied := false;
  begin
    perform public.admin_set_platform_staff(v_staff,array['support.read','support.read']::text[],true);
  exception when invalid_parameter_value then
    v_denied := true;
  end;
  if not v_denied then raise exception 'duplicate permissions were unexpectedly accepted'; end if;

  v_denied := false;
  begin
    perform public.admin_set_platform_staff(v_staff,array['couriers.read']::text[],true);
  exception when invalid_parameter_value then
    v_denied := true;
  end;
  if not v_denied then raise exception 'unsupported permissions were unexpectedly accepted'; end if;

  perform public.admin_set_platform_staff(v_staff,array['support.read']::text[],false);
  if exists (select 1 from public.platform_admin_staff where user_id=v_staff and is_active) then
    raise exception 'platform owner could not deactivate staff';
  end if;
end;
$test$;
