-- Harden staff management function resolution and remove email-bound owner identity.
-- This migration is a reviewed candidate; it must be replayed in disposable CI before production use.

create or replace function public.admin_set_platform_staff(
  p_user_id uuid,
  p_permissions text[],
  p_is_active boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_email text;
  v_permissions text[] := coalesce(p_permissions, '{}'::text[]);
  v_allowed constant text[] := array[
    'users.read','users.review',
    'organizations.read','organizations.moderate',
    'requests.read','requests.review',
    'subscriptions.read','subscriptions.manage',
    'finance.read','finance.manage',
    'delivery.read','delivery.manage',
    'ai.read','ai.manage',
    'reports.read','settings.read',
    'transport.read','transport.manage',
    'city.read','city.manage',
    'support.read','support.manage',
    'safety.read','safety.manage',
    'couriers.read','couriers.manage'
  ]::text[];
  v_old jsonb;
begin
  if (select auth.uid()) is null or not private.is_platform_admin() then
    raise exception 'Platform owner access required' using errcode = '42501';
  end if;
  if p_user_id is null or p_is_active is null then
    raise exception 'Target user and active state are required' using errcode = '22023';
  end if;
  if exists (select 1 from public.platform_admins a where a.user_id = p_user_id) then
    raise exception 'The platform owner cannot be managed as staff' using errcode = '42501';
  end if;
  if cardinality(v_permissions) <> cardinality(array(select distinct unnest(v_permissions))) then
    raise exception 'Duplicate permissions are not allowed' using errcode = '22023';
  end if;
  if not (v_permissions <@ v_allowed) then
    raise exception 'Unsupported platform permission' using errcode = '22023';
  end if;
  select u.email::text into v_email from auth.users u where u.id = p_user_id;
  if v_email is null then
    raise exception 'User account not found' using errcode = '22023';
  end if;
  select to_jsonb(s) into v_old
    from public.platform_admin_staff s where s.user_id = p_user_id;
  insert into public.platform_admin_staff(user_id, permissions, is_active, granted_by)
  values (p_user_id, v_permissions, p_is_active, (select auth.uid()))
  on conflict (user_id) do update
    set permissions = excluded.permissions,
        is_active = excluded.is_active,
        updated_at = now();
  insert into public.platform_admin_audit_log(actor_user_id, action, entity_type, entity_id, details)
  values ((select auth.uid()), 'platform_staff_upsert', 'platform_staff', p_user_id,
    jsonb_build_object('email', v_email, 'before', v_old,
      'permissions', v_permissions, 'is_active', p_is_active));
  return jsonb_build_object('user_id', p_user_id, 'email', v_email,
    'permissions', v_permissions, 'is_active', p_is_active);
end;
$function$;

revoke all on function public.admin_set_platform_staff(uuid, text[], boolean) from public, anon;
grant execute on function public.admin_set_platform_staff(uuid, text[], boolean) to authenticated;

create or replace function public.support_list_agents()
returns table (
  user_id uuid,
  full_name text,
  email text,
  is_supervisor boolean,
  departments text[]
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if (select auth.uid()) is null
     or not (
       public.admin_check_platform_permission('support.read')
       or public.admin_check_platform_permission('support.manage')
     ) then
    raise exception 'Support read permission required' using errcode = '42501';
  end if;

  return query
  select s.user_id,
         coalesce(p.full_name, ''),
         u.email::text,
         false,
         s.support_departments
  from public.platform_admin_staff s
  join auth.users u on u.id = s.user_id
  left join public.profiles p on p.id = s.user_id
  where s.is_active
    and 'support.read' = any(s.permissions)

  union

  -- Platform owner identity is derived from the protected owner registry,
  -- never from a mutable email address.
  select a.user_id,
         coalesce(p.full_name, ''),
         u.email::text,
         true,
         array['all']::text[]
  from public.platform_admins a
  join auth.users u on u.id = a.user_id
  left join public.profiles p on p.id = a.user_id

  order by 2, 3;
end;
$function$;

revoke all on function public.support_list_agents() from public, anon;
grant execute on function public.support_list_agents() to authenticated;
