
create or replace function public.admin_list_all_couriers()
returns table(user_id uuid,email text,display_name text,phone text,courier_type text,organization_id uuid,organization_name text,company_status text,approval_status text,is_available boolean,current_city text,last_seen_at timestamptz,active_tasks bigint,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $function$
begin
 if auth.uid() is null or not public.admin_check_platform_permission('couriers.read') then
  raise exception 'Courier read permission required' using errcode='42501';
 end if;
 return query
 select m.user_id,u.email::text,
  coalesce(nullif(cp.display_name,''),nullif(pr.full_name,''),u.email::text),
  coalesce(cp.phone,pr.phone),'company'::text,
  m.organization_id,o.name,coalesce(cp.company_status,'active'),null::text,
  coalesce(dp.is_available,false),dp.current_city,dp.last_seen_at,
  (select count(*) from public.delivery_courier_assignments a
   where a.provider_organization_id=m.organization_id and a.courier_user_id=m.user_id
    and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer')),
  m.created_at
 from public.memberships m
 join auth.users u on u.id=m.user_id
 join public.organizations o on o.id=m.organization_id
 left join public.delivery_courier_profiles cp on cp.organization_id=m.organization_id and cp.courier_user_id=m.user_id
 left join public.profiles pr on pr.id=m.user_id
 left join public.delivery_courier_presence dp on dp.organization_id=m.organization_id and dp.user_id=m.user_id
 where m.member_role='staff' and o.account_type='delivery_company'
 union all
 select p.user_id,u.email::text,p.display_name,p.phone,'free'::text,
  null::uuid,null::text,null::text,p.approval_status,
  coalesce(pp.is_available,false),pp.current_city,pp.last_seen_at,
  (select count(*) from public.platform_delivery_assignments a
   where a.courier_user_id=p.user_id and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer')),
  p.created_at
 from public.platform_courier_profiles p
 join auth.users u on u.id=p.user_id
 left join public.platform_courier_presence pp on pp.user_id=p.user_id
 order by 14 desc nulls last;
end;
$function$;

create or replace function public.admin_list_courier_live_map_points()
returns table(user_id uuid,email text,display_name text,courier_type text,organization_id uuid,organization_name text,latitude double precision,longitude double precision,is_available boolean,current_city text,last_seen_at timestamptz,active_tasks bigint)
language plpgsql stable security definer set search_path=''
as $function$
begin
 if auth.uid() is null or not public.admin_check_platform_permission('couriers.read') then
  raise exception 'Courier read permission required' using errcode='42501';
 end if;
 return query
 select m.user_id,u.email::text,
  coalesce(nullif(cp.display_name,''),nullif(pr.full_name,''),u.email::text),
  'company'::text,m.organization_id,o.name,dp.current_latitude,dp.current_longitude,
  coalesce(dp.is_available,false),dp.current_city,dp.last_seen_at,
  (select count(*) from public.delivery_courier_assignments a
   where a.provider_organization_id=m.organization_id and a.courier_user_id=m.user_id
    and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer'))
 from public.memberships m join auth.users u on u.id=m.user_id
 join public.organizations o on o.id=m.organization_id
 left join public.profiles pr on pr.id=m.user_id
 left join public.delivery_courier_profiles cp on cp.organization_id=m.organization_id and cp.courier_user_id=m.user_id
 left join public.delivery_courier_presence dp on dp.organization_id=m.organization_id and dp.user_id=m.user_id
 where m.member_role='staff' and o.account_type='delivery_company'
  and dp.current_latitude is not null and dp.current_longitude is not null
 union all
 select p.user_id,u.email::text,p.display_name,'free'::text,null::uuid,null::text,
  pp.current_latitude,pp.current_longitude,coalesce(pp.is_available,false),pp.current_city,pp.last_seen_at,
  (select count(*) from public.platform_delivery_assignments a
   where a.courier_user_id=p.user_id and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer'))
 from public.platform_courier_profiles p join auth.users u on u.id=p.user_id
 left join public.platform_courier_presence pp on pp.user_id=p.user_id
 where pp.current_latitude is not null and pp.current_longitude is not null
 order by 10 desc nulls last;
end;
$function$;
