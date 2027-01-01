
create or replace function public.admin_search_notification_recipients(p_query text)
returns table(user_id uuid,display_name text,email text,phone text,account_type text)
language plpgsql security definer set search_path=''
as $$
begin
 if not coalesce(private.has_platform_permission('reports.read'),false) then raise exception 'غير مصرح لك بالبحث عن المستلمين'; end if;
 if length(trim(coalesce(p_query,'')))<2 then return; end if;
 return query
 select u.id,
  coalesce(nullif(p.full_name,''),nullif(u.raw_user_meta_data->>'full_name',''),nullif(u.raw_user_meta_data->>'name',''),'مستخدم معارف')::text,
  u.email::text,coalesce(p.phone,'')::text,
  case
   when exists(select 1 from public.platform_courier_profiles cp where cp.user_id=u.id)
     or exists(select 1 from public.delivery_courier_profiles dcp where dcp.courier_user_id=u.id) then 'courier'
   when exists(select 1 from public.memberships m join public.organizations o on o.id=m.organization_id where m.user_id=u.id and o.account_type='restaurant') then 'restaurant'
   when exists(select 1 from public.memberships m join public.organizations o on o.id=m.organization_id where m.user_id=u.id and o.account_type='delivery_company') then 'delivery_company'
   when exists(select 1 from public.memberships m where m.user_id=u.id) then 'provider'
   else 'customer'
  end::text
 from auth.users u left join public.profiles p on p.id=u.id
 where coalesce(p.full_name,'') ilike '%'||trim(p_query)||'%'
   or coalesce(p.phone,'') ilike '%'||trim(p_query)||'%'
   or coalesce(u.email,'') ilike '%'||trim(p_query)||'%'
 order by coalesce(p.full_name,u.email) nulls last limit 40;
end;
$$;
