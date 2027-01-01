
create or replace function public.enqueue_restaurant_external_delivery_partners()
returns trigger
language plpgsql
security definer
set search_path=''
as $$
declare v_restaurant uuid;
begin
 if new.request_type<>'delivery' then return new; end if;
 v_restaurant:=new.organization_id;
 if not exists(select 1 from public.organizations o where o.id=v_restaurant and o.account_type='restaurant') then
  if new.parent_request_id is not null then
   select p.targeted_provider_organization_id into v_restaurant
   from public.service_requests p where p.id=new.parent_request_id and p.request_type='food_order';
  end if;
 end if;
 if v_restaurant is null or not exists(select 1 from public.organizations o where o.id=v_restaurant and o.account_type='restaurant') then
  return new;
 end if;
 insert into public.restaurant_external_delivery_dispatch(
  delivery_request_id,restaurant_organization_id,delivery_organization_id,partner_priority,status
 )
 select new.id,v_restaurant,p.delivery_organization_id,p.priority,'pending'
 from public.restaurant_delivery_partners p
 join public.organizations d on d.id=p.delivery_organization_id
 where p.restaurant_organization_id=v_restaurant and p.is_active=true
  and d.account_type='delivery_company' and d.is_listed=true
 on conflict(delivery_request_id,delivery_organization_id) do update
  set partner_priority=excluded.partner_priority,updated_at=now()
  where public.restaurant_external_delivery_dispatch.status='pending';
 return new;
end;
$$;

create or replace function public.save_restaurant_delivery_partner(
 p_restaurant_organization_id uuid,p_delivery_organization_id uuid,p_priority integer,p_is_active boolean default true
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare v_id uuid;
begin
 if not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])
  or not exists(select 1 from public.organizations where id=p_restaurant_organization_id and account_type='restaurant') then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;
 if not exists(select 1 from public.organizations where id=p_delivery_organization_id and account_type='delivery_company' and is_listed=true) then
  raise exception 'Selected delivery company is not available';
 end if;
 if p_priority not between 1 and 20 then raise exception 'Priority must be between 1 and 20'; end if;
 update public.restaurant_delivery_partners set priority=20
 where restaurant_organization_id=p_restaurant_organization_id
  and priority=p_priority and delivery_organization_id<>p_delivery_organization_id;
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
