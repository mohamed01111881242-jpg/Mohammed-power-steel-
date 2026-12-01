-- Isolated per-company parcel route quotes.
-- Additive migration: preserve every company's quote independently.
create table if not exists public.delivery_route_quotes (
  id uuid primary key default gen_random_uuid(),
  delivery_request_id uuid not null references public.service_requests(id) on delete cascade,
  organization_id uuid references public.organizations(id) on delete cascade,
  pricing_rule_id uuid not null references public.delivery_pricing_rules(id) on delete restrict,
  road_distance_km numeric(10,2) not null check (road_distance_km > 0 and road_distance_km <= 2000),
  delivery_fee_egp numeric(12,2) not null check (delivery_fee_egp >= 0),
  quote_created_at timestamptz not null default now(),
  quote_expires_at timestamptz not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (quote_expires_at > quote_created_at)
);
create unique index if not exists delivery_route_quotes_global_uidx
  on public.delivery_route_quotes(delivery_request_id) where organization_id is null;
create unique index if not exists delivery_route_quotes_company_uidx
  on public.delivery_route_quotes(delivery_request_id,organization_id) where organization_id is not null;
create index if not exists delivery_route_quotes_expiry_idx
  on public.delivery_route_quotes(quote_expires_at);

alter table public.offers add column if not exists delivery_route_quote_id uuid references public.delivery_route_quotes(id) on delete set null;
create index if not exists offers_delivery_route_quote_id_idx on public.offers(delivery_route_quote_id) where delivery_route_quote_id is not null;
alter table public.delivery_route_quotes enable row level security;
revoke all on public.delivery_route_quotes from public,anon,authenticated;

create or replace function public.invalidate_delivery_route_quotes_on_route_change()
returns trigger
language plpgsql security definer set search_path=''
as $$
begin
 if old.trip_type is distinct from new.trip_type
    or old.pickup_address is distinct from new.pickup_address
    or old.pickup_latitude is distinct from new.pickup_latitude
    or old.pickup_longitude is distinct from new.pickup_longitude
    or old.dropoff_address is distinct from new.dropoff_address
    or old.dropoff_latitude is distinct from new.dropoff_latitude
    or old.dropoff_longitude is distinct from new.dropoff_longitude then
   if exists(select 1 from public.offers o where o.request_id=new.delivery_request_id) then
     raise exception 'Parcel route cannot be changed after a company offer has been submitted';
   end if;
   delete from public.delivery_route_quotes where delivery_request_id=new.delivery_request_id;
 end if;
 return new;
end;
$$;
drop trigger if exists invalidate_delivery_route_quotes_on_route_change on public.delivery_route_details;
create trigger invalidate_delivery_route_quotes_on_route_change
after update on public.delivery_route_details
for each row execute function public.invalidate_delivery_route_quotes_on_route_change();
revoke all on function public.invalidate_delivery_route_quotes_on_route_change() from public,anon,authenticated;

create or replace function public.validate_offer_delivery_route_quote()
returns trigger
language plpgsql security definer set search_path=''
as $$
begin
 if new.delivery_route_quote_id is not null and not exists(
   select 1 from public.delivery_route_quotes q
   where q.id=new.delivery_route_quote_id
     and q.delivery_request_id=new.request_id
     and q.organization_id=new.provider_organization_id
 ) then
   raise exception 'Delivery route quote must belong to this request and this delivery company'
     using errcode='23514';
 end if;
 return new;
end;
$$;
drop trigger if exists validate_offer_delivery_route_quote on public.offers;
create trigger validate_offer_delivery_route_quote
before insert or update of delivery_route_quote_id,request_id,provider_organization_id
on public.offers
for each row execute function public.validate_offer_delivery_route_quote();
revoke all on function public.validate_offer_delivery_route_quote() from public,anon,authenticated;

create or replace function public.save_delivery_route_quote(
 p_delivery_request_id uuid,p_organization_id uuid,p_pricing_rule_id uuid,
 p_road_distance_km numeric,p_delivery_fee_egp numeric,p_quote_expires_at timestamptz
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare v_id uuid;
begin
 if p_road_distance_km is null or p_road_distance_km<=0 or p_road_distance_km>2000
    or p_delivery_fee_egp is null or p_delivery_fee_egp<0
    or p_quote_expires_at<=now() then
   raise exception 'Invalid route quote values';
 end if;
 if not exists(select 1 from public.service_requests r
   where r.id=p_delivery_request_id and r.request_type='delivery') then
   raise exception 'Delivery request not found';
 end if;
 if not exists(select 1 from public.delivery_pricing_rules r
   where r.id=p_pricing_rule_id and r.is_active) then
   raise exception 'Pricing rule is not active';
 end if;
 if p_organization_id is null then
   insert into public.delivery_route_quotes(delivery_request_id,organization_id,pricing_rule_id,road_distance_km,delivery_fee_egp,quote_expires_at)
   values(p_delivery_request_id,null,p_pricing_rule_id,p_road_distance_km,p_delivery_fee_egp,p_quote_expires_at)
   on conflict (delivery_request_id) where organization_id is null
   do update set pricing_rule_id=excluded.pricing_rule_id,road_distance_km=excluded.road_distance_km,
     delivery_fee_egp=excluded.delivery_fee_egp,quote_created_at=now(),
     quote_expires_at=excluded.quote_expires_at,updated_at=now()
   returning id into v_id;
 else
   insert into public.delivery_route_quotes(delivery_request_id,organization_id,pricing_rule_id,road_distance_km,delivery_fee_egp,quote_expires_at)
   values(p_delivery_request_id,p_organization_id,p_pricing_rule_id,p_road_distance_km,p_delivery_fee_egp,p_quote_expires_at)
   on conflict (delivery_request_id,organization_id) where organization_id is not null
   do update set pricing_rule_id=excluded.pricing_rule_id,road_distance_km=excluded.road_distance_km,
     delivery_fee_egp=excluded.delivery_fee_egp,quote_created_at=now(),
     quote_expires_at=excluded.quote_expires_at,updated_at=now()
   returning id into v_id;
 end if;
 return v_id;
end;
$$;
revoke all on function public.save_delivery_route_quote(uuid,uuid,uuid,numeric,numeric,timestamptz) from public,anon,authenticated;
grant execute on function public.save_delivery_route_quote(uuid,uuid,uuid,numeric,numeric,timestamptz) to service_role;
