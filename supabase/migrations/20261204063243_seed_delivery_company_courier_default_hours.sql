create or replace function private.seed_delivery_company_operating_hours()
returns trigger
language plpgsql
security definer
set search_path=''
as $$
begin
 if new.account_type='delivery_company' then
  insert into public.organization_operating_hours(
   organization_id,weekday,opens_at,closes_at,is_closed,timezone
  )
  select new.id,d,'09:00'::time,'02:00'::time,false,'Africa/Cairo'
  from generate_series(0,6) d
  on conflict(organization_id,weekday) do nothing;
 end if;
 return new;
end;
$$;

create or replace function private.seed_delivery_courier_operating_hours()
returns trigger
language plpgsql
security definer
set search_path=''
as $$
begin
 if new.member_role='staff' and exists(
  select 1 from public.organizations o
  where o.id=new.organization_id and o.account_type='delivery_company'
 ) then
  insert into public.courier_operating_hours(
   organization_id,courier_user_id,weekday,opens_at,closes_at,is_off,timezone
  )
  select new.organization_id,new.user_id,d,'09:00'::time,'02:00'::time,false,'Africa/Cairo'
  from generate_series(0,6) d
  on conflict(organization_id,courier_user_id,weekday) do nothing;
 end if;
 return new;
end;
$$;

drop trigger if exists seed_delivery_company_operating_hours_after_insert on public.organizations;
create trigger seed_delivery_company_operating_hours_after_insert
after insert on public.organizations
for each row execute function private.seed_delivery_company_operating_hours();

drop trigger if exists seed_delivery_courier_operating_hours_after_insert on public.memberships;
create trigger seed_delivery_courier_operating_hours_after_insert
after insert on public.memberships
for each row execute function private.seed_delivery_courier_operating_hours();

drop trigger if exists seed_delivery_courier_operating_hours_after_update on public.memberships;
create trigger seed_delivery_courier_operating_hours_after_update
after update of member_role,organization_id on public.memberships
for each row execute function private.seed_delivery_courier_operating_hours();

insert into public.organization_operating_hours(organization_id,weekday,opens_at,closes_at,is_closed,timezone)
select o.id,d,'09:00'::time,'02:00'::time,false,'Africa/Cairo'
from public.organizations o cross join generate_series(0,6) d
where o.account_type='delivery_company'
on conflict(organization_id,weekday) do nothing;

insert into public.courier_operating_hours(organization_id,courier_user_id,weekday,opens_at,closes_at,is_off,timezone)
select m.organization_id,m.user_id,d,'09:00'::time,'02:00'::time,false,'Africa/Cairo'
from public.memberships m
join public.organizations o on o.id=m.organization_id and o.account_type='delivery_company'
cross join generate_series(0,6) d
where m.member_role='staff'
on conflict(organization_id,courier_user_id,weekday) do nothing;