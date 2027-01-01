create or replace function public.support_list_agents()
returns table(user_id uuid, full_name text, email text, is_supervisor boolean)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if auth.uid() is null or not public.admin_check_platform_permission('support.read') then
    raise exception 'Support read permission required' using errcode='42501';
  end if;
  return query
  select s.user_id,coalesce(p.full_name,''),u.email::text,
         ('support.manage'=any(s.permissions) or exists(select 1 from public.platform_admins a where a.user_id=s.user_id))
  from public.platform_admin_staff s
  join auth.users u on u.id=s.user_id
  left join public.profiles p on p.id=s.user_id
  where s.is_active and 'support.read'=any(s.permissions)
  union
  select a.user_id,coalesce(p.full_name,''),u.email::text,true
  from public.platform_admins a
  join auth.users u on u.id=a.user_id
  left join public.profiles p on p.id=a.user_id
  order by 2,3;
end;
$$;
