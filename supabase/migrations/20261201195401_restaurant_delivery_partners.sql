-- Restaurant preference order for preferred and backup delivery companies.
create table if not exists public.restaurant_delivery_partners (
  id uuid primary key default gen_random_uuid(),
  restaurant_organization_id uuid not null references public.organizations(id) on delete cascade,
  delivery_organization_id uuid not null references public.organizations(id) on delete restrict,
  priority integer not null default 1 check (priority between 1 and 20),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(restaurant_organization_id,delivery_organization_id),
  unique(restaurant_organization_id,priority)
);
alter table public.restaurant_delivery_partners drop constraint if exists restaurant_delivery_partners_restaurant_organization_id_priority_key;
alter table public.restaurant_delivery_partners enable row level security;
revoke all on public.restaurant_delivery_partners from public,anon,authenticated;

create or replace function public.list_delivery_company_directory()
returns table(organization_id uuid,company_name text,city text)
language plpgsql stable security definer set search_path=''
as $$
begin
 if (select auth.uid()) is null then raise exception 'Sign in is required' using errcode='42501'; end if;
 return query select o.id,o.name,o.city from public.organizations o
 where o.account_type='delivery_company' and o.is_listed=true
 order by o.name limit 300;
end;
$$;

create or replace function public.list_restaurant_delivery_partners(p_restaurant_organization_id uuid)
returns table(partner_id uuid,delivery_organization_id uuid,company_name text,city text,priority integer,is_active boolean)
language plpgsql stable security definer set search_path=''
as $$
begin
 if not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager']) then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;
 return query
 select p.id,p.delivery_organization_id,o.name,o.city,p.priority,p.is_active
 from public.restaurant_delivery_partners p
 join public.organizations o on o.id=p.delivery_organization_id
 where p.restaurant_organization_id=p_restaurant_organization_id
 order by p.priority,p.created_at;
end;
$$;

create or replace function public.save_restaurant_delivery_partner(
 p_restaurant_organization_id uuid,p_delivery_organization_id uuid,p_priority integer,p_is_active boolean default true
)
returns uuid language plpgsql security definer set search_path=''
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
 -- Move any existing row at this priority to a free high slot before upsert.
 update public.restaurant_delivery_partners set priority=20
 where restaurant_organization_id=p_restaurant_organization_id
   and priority=p_priority and delivery_organization_id<>p_delivery_organization_id;
 insert into public.restaurant_delivery_partners(
  restaurant_organization_id,delivery_organization_id,priority,is_active
 ) values(p_restaurant_organization_id,p_delivery_organization_id,p_priority,p_is_active)
 on conflict(restaurant_organization_id,delivery_organization_id) do update set
  priority=excluded.priority,is_active=excluded.is_active,updated_at=now()
 returning id into v_id;
 return v_id;
end;
$$;

create or replace function public.remove_restaurant_delivery_partner(p_restaurant_organization_id uuid,p_partner_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager']) then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;
 delete from public.restaurant_delivery_partners
 where id=p_partner_id and restaurant_organization_id=p_restaurant_organization_id;
end;
$$;

revoke all on function public.list_delivery_company_directory() from public,anon;
revoke all on function public.list_restaurant_delivery_partners(uuid) from public,anon;
revoke all on function public.save_restaurant_delivery_partner(uuid,uuid,integer,boolean) from public,anon;
revoke all on function public.remove_restaurant_delivery_partner(uuid,uuid) from public,anon;
grant execute on function public.list_delivery_company_directory() to authenticated;
grant execute on function public.list_restaurant_delivery_partners(uuid) to authenticated;
grant execute on function public.save_restaurant_delivery_partner(uuid,uuid,integer,boolean) to authenticated;
grant execute on function public.remove_restaurant_delivery_partner(uuid,uuid) to authenticated;
