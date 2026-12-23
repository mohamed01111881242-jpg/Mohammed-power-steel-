-- Enforce service-area eligibility and keep external delivery offers out of marketplace negotiation.
create or replace function public.list_external_delivery_partner_requests(p_organization_id uuid)
returns table(delivery_request_id uuid,dispatch_id uuid,restaurant_organization_id uuid,restaurant_name text,request_title text,request_city text,request_details text,pickup_address text,pickup_latitude double precision,pickup_longitude double precision,dropoff_address text,dropoff_latitude double precision,dropoff_longitude double precision,ready_at timestamptz,partner_priority integer,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
begin
 if not private.has_org_role(p_organization_id,array['owner','admin','manager'])
    or not exists(select 1 from public.organizations where id=p_organization_id and account_type='delivery_company') then
  raise exception 'Delivery company manager access required' using errcode='42501';
 end if;
 return query
 select d.delivery_request_id,d.id,d.restaurant_organization_id,rorg.name,r.title,r.city,r.details,
  pl.pickup_address,pl.pickup_latitude,pl.pickup_longitude,h.dropoff_address,h.dropoff_latitude,h.dropoff_longitude,
  pl.ready_at,d.partner_priority,d.created_at
 from public.restaurant_external_delivery_dispatch d
 join public.service_requests r on r.id=d.delivery_request_id and r.status not in ('cancelled','completed')
 join public.organizations rorg on rorg.id=d.restaurant_organization_id
 join public.delivery_request_pickup_locations pl on pl.delivery_request_id=d.delivery_request_id
 join public.delivery_handoff_details h on h.request_id=d.delivery_request_id
 where d.delivery_organization_id=p_organization_id and d.status='pending'
  and exists(select 1 from public.delivery_coverage_areas ca
    where ca.organization_id=p_organization_id and ca.is_active
      and lower(trim(ca.city))=lower(trim(r.city)))
  and not exists(select 1 from public.restaurant_external_delivery_dispatch x where x.delivery_request_id=d.delivery_request_id and x.status='accepted')
 order by d.partner_priority,d.created_at limit 100;
end; $$;

create or replace function public.list_restaurant_external_delivery_status(p_delivery_request_id uuid)
returns table(delivery_organization_id uuid,company_name text,partner_priority integer,status text,responded_at timestamptz,response_notes text)
language plpgsql stable security definer set search_path=''
as $$
declare v_restaurant uuid; v_city text;
begin
 select organization_id,city into v_restaurant,v_city from public.service_requests where id=p_delivery_request_id and request_type='delivery';
 if v_restaurant is null or not private.has_org_role(v_restaurant,array['owner','admin','manager']) then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;
 return query select d.delivery_organization_id,o.name,d.partner_priority,
  case when d.status='pending' and not exists(
    select 1 from public.delivery_coverage_areas ca
    where ca.organization_id=d.delivery_organization_id and ca.is_active
      and lower(trim(ca.city))=lower(trim(v_city))
  ) then 'no_coverage' else d.status end,
  d.responded_at,d.response_notes
 from public.restaurant_external_delivery_dispatch d join public.organizations o on o.id=d.delivery_organization_id
 where d.delivery_request_id=p_delivery_request_id order by d.partner_priority;
end; $$;

create or replace function private.create_negotiation_session_for_offer()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_customer_org uuid; v_request_title text;
begin
 select r.organization_id,r.title into v_customer_org,v_request_title
 from public.service_requests r where r.id=new.request_id;
 if v_request_title like 'طلب توصيل خارجي:%' then return new; end if;
 if v_customer_org is not null then
  insert into public.negotiation_sessions(request_id,offer_id,customer_organization_id,provider_organization_id)
  values(new.request_id,new.id,v_customer_org,new.provider_organization_id)
  on conflict(offer_id) do nothing;
 end if;
 return new;
end; $$;