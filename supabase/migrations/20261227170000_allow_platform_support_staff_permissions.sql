-- Keep delegated support permissions in the canonical platform staff allow-list.
-- Allow the unified support desk permissions on platform staff.
-- The support RPCs already check these permission keys; the original staff
-- constraint only allowed the pre-support platform permission set.

alter table public.platform_admin_staff
  drop constraint if exists platform_admin_staff_permissions_allowed;

alter table public.platform_admin_staff
  add constraint platform_admin_staff_permissions_allowed check (
    permissions <@ array[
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
    ]::text[]
  );

-- Keep the owner-managed staff RPC allowlist in sync with the table constraint.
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
    raise exception 'Platform owner access required';
  end if;
  if p_user_id is null or p_is_active is null then
    raise exception 'Target user and active state are required';
  end if;
  if exists (select 1 from public.platform_admins a where a.user_id = p_user_id) then
    raise exception 'The platform owner cannot be managed as staff';
  end if;
  if cardinality(v_permissions) <> cardinality(array(select distinct unnest(v_permissions))) then
    raise exception 'Duplicate permissions are not allowed';
  end if;
  if not (v_permissions <@ v_allowed) then
    raise exception 'Unsupported platform permission';
  end if;
  select email into v_email from auth.users where id = p_user_id;
  if v_email is null then raise exception 'User account not found'; end if;
  select to_jsonb(s) into v_old from public.platform_admin_staff s where s.user_id=p_user_id;
  insert into public.platform_admin_staff(user_id,permissions,is_active,granted_by)
  values(p_user_id,v_permissions,p_is_active,auth.uid())
  on conflict(user_id) do update
    set permissions=excluded.permissions,
        is_active=excluded.is_active,
        updated_at=now();
  insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'platform_staff_upsert','platform_staff',p_user_id,
    jsonb_build_object('email',v_email,'before',v_old,
      'permissions',v_permissions,'is_active',p_is_active));
  return jsonb_build_object('user_id',p_user_id,'email',v_email,
    'permissions',v_permissions,'is_active',p_is_active);
end;
$function$;
revoke all on function public.admin_set_platform_staff(uuid,text[],boolean) from public, anon;
grant execute on function public.admin_set_platform_staff(uuid,text[],boolean) to authenticated;
