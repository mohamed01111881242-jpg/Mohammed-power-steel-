-- Separate delegated platform staff from the immutable platform owner.
create table if not exists public.platform_admin_staff (
  user_id uuid primary key references auth.users(id) on delete cascade,
  permissions text[] not null default '{}',
  is_active boolean not null default true,
  granted_by uuid not null references auth.users(id),
  granted_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint platform_admin_staff_permissions_allowed check (
    permissions <@ array[
      'users.read','users.review',
      'organizations.read','organizations.moderate',
      'requests.read','requests.review',
      'subscriptions.read','subscriptions.manage',
      'finance.read','finance.manage',
      'delivery.read','delivery.manage',
      'ai.read','ai.manage',
      'reports.read','settings.read'
    ]::text[]
  )
);
alter table public.platform_admin_staff enable row level security;
revoke all on public.platform_admin_staff from anon, authenticated;

create or replace function private.has_platform_permission(p_permission text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select coalesce(
    private.is_platform_admin()
    or exists (
      select 1 from public.platform_admin_staff s
      where s.user_id = (select auth.uid())
        and s.is_active = true
        and p_permission = any(s.permissions)
    ), false
  );
$function$;
revoke all on function private.has_platform_permission(text) from public, anon;
grant execute on function private.has_platform_permission(text) to authenticated;

create or replace function public.admin_list_platform_staff()
returns table (
  user_id uuid,
  email text,
  full_name text,
  phone text,
  permissions text[],
  is_active boolean,
  granted_at timestamptz,
  updated_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if (select auth.uid()) is null or not private.is_platform_admin() then
    raise exception 'Platform owner access required';
  end if;
  return query
  select s.user_id, u.email::text, coalesce(p.full_name,''), p.phone,
         s.permissions, s.is_active, s.granted_at, s.updated_at
  from public.platform_admin_staff s
  join auth.users u on u.id = s.user_id
  left join public.profiles p on p.id = s.user_id
  order by s.granted_at desc;
end;
$function$;
revoke all on function public.admin_list_platform_staff() from public, anon;
grant execute on function public.admin_list_platform_staff() to authenticated;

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
    'reports.read','settings.read'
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
