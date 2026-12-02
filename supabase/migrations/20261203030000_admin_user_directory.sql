create or replace function public.admin_list_platform_users(
  p_search text default null,
  p_limit integer default 100
)
returns table(
  user_id uuid,
  email text,
  full_name text,
  phone text,
  city text,
  created_at timestamptz,
  last_sign_in_at timestamptz,
  organizations_count bigint,
  organization_names text[]
)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_search text := nullif(btrim(coalesce(p_search,'')),'');
  v_limit integer := greatest(1,least(coalesce(p_limit,100),200));
begin
  if (select auth.uid()) is null
     or not private.has_platform_permission('users.read') then
    raise exception 'Missing users.read permission';
  end if;
  return query
  select
    u.id,
    u.email::text,
    coalesce(p.full_name,''),
    p.phone,
    p.city,
    u.created_at,
    u.last_sign_in_at,
    count(o.id)::bigint,
    coalesce(array_agg(distinct o.name) filter (where o.id is not null),'{}'::text[])
  from auth.users u
  left join public.profiles p on p.id=u.id
  left join public.organizations o on o.created_by=u.id
  where v_search is null
     or coalesce(p.full_name,'') ilike '%'||v_search||'%'
     or coalesce(u.email,'') ilike '%'||v_search||'%'
     or coalesce(p.phone,'') ilike '%'||v_search||'%'
     or u.id::text ilike '%'||v_search||'%'
  group by u.id,p.full_name,p.phone,p.city,u.created_at,u.last_sign_in_at
  order by u.created_at desc
  limit v_limit;
end;
$function$;
revoke all on function public.admin_list_platform_users(text,integer) from public, anon;
grant execute on function public.admin_list_platform_users(text,integer) to authenticated;