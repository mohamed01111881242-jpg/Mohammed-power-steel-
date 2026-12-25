
create or replace function public.list_restaurant_delivery_company_options(p_restaurant_organization_id uuid)
returns table(delivery_organization_id uuid,company_name text,company_city text,coverage_cities text[])
language plpgsql stable security definer set search_path=''
as $$
declare v_city text;
begin
 if not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])
  or not exists(select 1 from public.organizations where id=p_restaurant_organization_id and account_type='restaurant') then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;
 select city into v_city from public.organizations where id=p_restaurant_organization_id;
 return query
 select o.id,o.name,o.city,array_agg(distinct ca.city order by ca.city)
 from public.organizations o
 join public.delivery_coverage_areas ca on ca.organization_id=o.id and ca.is_active
 where o.account_type='delivery_company' and o.is_listed=true
  and private.normalize_maaref_city(ca.city)=private.normalize_maaref_city(v_city)
 group by o.id,o.name,o.city order by o.name;
end;
$$;
revoke all on function public.list_restaurant_delivery_company_options(uuid) from public,anon;
grant execute on function public.list_restaurant_delivery_company_options(uuid) to authenticated;

create or replace function public.save_restaurant_delivery_partner(
 p_restaurant_organization_id uuid,p_delivery_organization_id uuid,p_priority integer,p_is_active boolean default true
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare v_id uuid; v_free_priority integer;
begin
 if not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])
  or not exists(select 1 from public.organizations where id=p_restaurant_organization_id and account_type='restaurant') then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;
 if not exists(select 1 from public.organizations where id=p_delivery_organization_id and account_type='delivery_company' and is_listed=true) then
  raise exception 'Selected delivery company is not available';
 end if;
 if p_priority not between 1 and 20 then raise exception 'Priority must be between 1 and 20'; end if;
 if exists(select 1 from public.restaurant_delivery_partners
  where restaurant_organization_id=p_restaurant_organization_id and priority=p_priority
   and delivery_organization_id<>p_delivery_organization_id) then
  select n into v_free_priority from generate_series(20,1,-1) n
  where not exists(select 1 from public.restaurant_delivery_partners x
   where x.restaurant_organization_id=p_restaurant_organization_id and x.priority=n)
  limit 1;
  if v_free_priority is null then raise exception 'وصلت إلى الحد الأقصى لشركات التوصيل المرتبطة (20 شركة).'; end if;
  update public.restaurant_delivery_partners set priority=v_free_priority
  where restaurant_organization_id=p_restaurant_organization_id and priority=p_priority
   and delivery_organization_id<>p_delivery_organization_id;
 end if;
 insert into public.restaurant_delivery_partners(restaurant_organization_id,delivery_organization_id,priority,is_active)
 values(p_restaurant_organization_id,p_delivery_organization_id,p_priority,p_is_active)
 on conflict(restaurant_organization_id,delivery_organization_id) do update
  set priority=excluded.priority,is_active=excluded.is_active,updated_at=now()
 returning id into v_id;
 if p_is_active then
  insert into public.restaurant_external_delivery_dispatch(
   delivery_request_id,restaurant_organization_id,delivery_organization_id,partner_priority,status
  )
  select d.id,p_restaurant_organization_id,p_delivery_organization_id,p_priority,'pending'
  from public.service_requests d
  where d.request_type='delivery' and d.organization_id=p_restaurant_organization_id
   and d.status in ('open','in_progress')
   and not exists(select 1 from public.restaurant_external_delivery_dispatch x
    where x.delivery_request_id=d.id and x.delivery_organization_id=p_delivery_organization_id)
  on conflict(delivery_request_id,delivery_organization_id) do nothing;
 end if;
 return v_id;
end;
$$;
