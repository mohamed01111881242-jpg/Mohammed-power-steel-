
create or replace function public.update_courier_presence(
 p_organization_id uuid,p_is_available boolean,p_latitude double precision default null,
 p_longitude double precision default null,p_city text default null
) returns void
language plpgsql security definer set search_path=''
as $function$
begin
 if (select auth.uid()) is null
    or not private.is_org_member(p_organization_id)
    or not exists(select 1 from public.organizations o where o.id=p_organization_id and o.account_type='delivery_company') then
  raise exception 'Delivery company membership required' using errcode='42501';
 end if;
 if exists(select 1 from public.delivery_courier_profiles p where p.organization_id=p_organization_id and p.courier_user_id=(select auth.uid()) and p.company_status='suspended') and p_is_available then
  raise exception 'Your courier account is suspended by the company. Contact the company manager.' using errcode='42501';
 end if;
 if (p_latitude is null) <> (p_longitude is null)
    or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then
  if p_latitude is not null or p_longitude is not null then raise exception 'Invalid courier coordinates'; end if;
 end if;
 insert into public.delivery_courier_presence(organization_id,user_id,is_available,current_latitude,current_longitude,current_city,last_seen_at,updated_at)
 values(p_organization_id,(select auth.uid()),p_is_available,p_latitude,p_longitude,nullif(trim(p_city),''),now(),now())
 on conflict(organization_id,user_id) do update set
  is_available=excluded.is_available,
  current_latitude=coalesce(excluded.current_latitude,public.delivery_courier_presence.current_latitude),
  current_longitude=coalesce(excluded.current_longitude,public.delivery_courier_presence.current_longitude),
  current_city=coalesce(excluded.current_city,public.delivery_courier_presence.current_city),
  last_seen_at=now(),updated_at=now();
end;
$function$;

create or replace function public.list_delivery_couriers(p_delivery_request_id uuid)
returns table(user_id uuid,email text,member_role text,is_available boolean,current_latitude double precision,current_longitude double precision,current_city text,active_task_count integer,last_seen_at timestamptz)
language plpgsql stable security definer set search_path=''
as $function$
declare v_org uuid;
begin
 select o.provider_organization_id into v_org
 from public.offers o join public.organizations org on org.id=o.provider_organization_id and org.account_type='delivery_company'
 where o.request_id=p_delivery_request_id and o.status='accepted';
 if v_org is null or not private.has_org_role(v_org,array['owner','admin','manager']) then
  raise exception 'Delivery company manager access required' using errcode='42501';
 end if;
 return query
 select m.user_id,u.email::text,m.member_role,coalesce(p.is_available,false),
  p.current_latitude,p.current_longitude,p.current_city,
  (select count(*)::integer from public.delivery_courier_assignments a where a.courier_user_id=m.user_id and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')),
  p.last_seen_at
 from public.memberships m join auth.users u on u.id=m.user_id
 left join public.delivery_courier_presence p on p.organization_id=m.organization_id and p.user_id=m.user_id
 where m.organization_id=v_org and m.member_role='staff'
  and not exists(select 1 from public.delivery_courier_profiles cp where cp.organization_id=v_org and cp.courier_user_id=m.user_id and cp.company_status='suspended')
 order by case when coalesce(p.is_available,false) and p.last_seen_at>now()-interval '3 minutes' then 0 else 1 end,
  (select count(*) from public.delivery_courier_assignments a where a.courier_user_id=m.user_id and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')),
  p.last_seen_at desc nulls last;
end;
$function$;
