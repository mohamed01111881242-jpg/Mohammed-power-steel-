-- Read APIs and server-side dispatch eligibility for courier schedules.
create or replace function public.get_organization_weekly_hours(p_organization_id uuid)
returns setof public.organization_operating_hours
language plpgsql stable security definer set search_path=''
as $$
begin
 if not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
  raise exception 'Organization manager access required' using errcode='42501';
 end if;
 return query select * from public.organization_operating_hours
  where organization_id=p_organization_id order by weekday;
end;
$$;

create or replace function public.get_courier_weekly_hours(p_organization_id uuid)
returns setof public.courier_operating_hours
language plpgsql stable security definer set search_path=''
as $$
begin
 if not private.is_org_member(p_organization_id) then
  raise exception 'Courier company membership required' using errcode='42501';
 end if;
 return query select * from public.courier_operating_hours
  where organization_id=p_organization_id and courier_user_id=(select auth.uid())
  order by weekday;
end;
$$;

create or replace function public.get_restaurant_weekly_hours(p_restaurant_organization_id uuid)
returns setof public.restaurant_operating_hours
language plpgsql stable security definer set search_path=''
as $$
begin
 if not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager']) then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;
 return query select * from public.restaurant_operating_hours
  where restaurant_organization_id=p_restaurant_organization_id order by weekday;
end;
$$;

create or replace function public.get_delivery_coverage_areas(p_organization_id uuid)
returns setof public.delivery_coverage_areas
language plpgsql stable security definer set search_path=''
as $$
begin
 if not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
  raise exception 'Delivery company manager access required' using errcode='42501';
 end if;
 return query select * from public.delivery_coverage_areas
  where organization_id=p_organization_id order by city,area;
end;
$$;

create or replace function public.is_courier_scheduled_now(p_organization_id uuid,p_courier_user_id uuid)
returns boolean language plpgsql stable security definer set search_path=''
as $$
declare v_row public.courier_operating_hours%rowtype;
 v_local timestamp; v_dow integer; v_prev integer; v_tz text;
begin
 select coalesce((select timezone from public.courier_operating_hours
  where organization_id=p_organization_id and courier_user_id=p_courier_user_id limit 1),'Africa/Cairo') into v_tz;
 v_local:=now() at time zone v_tz; v_dow:=extract(dow from v_local)::integer; v_prev:=(v_dow+6)%7;
 select * into v_row from public.courier_operating_hours
  where organization_id=p_organization_id and courier_user_id=p_courier_user_id and weekday=v_dow;
 if found and not v_row.is_off then
  if v_row.closes_at>v_row.opens_at and v_local::time>=v_row.opens_at and v_local::time<v_row.closes_at then return true; end if;
  if v_row.closes_at<v_row.opens_at and v_local::time>=v_row.opens_at then return true; end if;
 end if;
 select * into v_row from public.courier_operating_hours
  where organization_id=p_organization_id and courier_user_id=p_courier_user_id and weekday=v_prev;
 return found and not v_row.is_off and v_row.closes_at<v_row.opens_at and v_local::time<v_row.closes_at;
end;
$$;

create or replace function public.is_restaurant_open_now(p_organization_id uuid)
returns boolean language plpgsql stable security definer set search_path=''
as $$
declare v_row public.restaurant_operating_hours%rowtype;
 v_local timestamp; v_dow integer; v_prev integer; v_tz text;
begin
 select coalesce((select timezone from public.restaurant_operating_hours
  where restaurant_organization_id=p_organization_id limit 1),'Africa/Cairo') into v_tz;
 v_local:=now() at time zone v_tz; v_dow:=extract(dow from v_local)::integer; v_prev:=(v_dow+6)%7;
 select * into v_row from public.restaurant_operating_hours
  where restaurant_organization_id=p_organization_id and weekday=v_dow;
 if found and not v_row.is_closed then
  if v_row.closes_at>v_row.opens_at and v_local::time>=v_row.opens_at and v_local::time<v_row.closes_at then return true; end if;
  if v_row.closes_at<v_row.opens_at and v_local::time>=v_row.opens_at then return true; end if;
 end if;
 select * into v_row from public.restaurant_operating_hours
  where restaurant_organization_id=p_organization_id and weekday=v_prev;
 return found and not v_row.is_closed and v_row.closes_at<v_row.opens_at and v_local::time<v_row.closes_at;
end;
$$;

-- Fix company overnight schedule handling.
create or replace function public.is_organization_open_now(p_organization_id uuid)
returns boolean language plpgsql stable security definer set search_path=''
as $$
declare v_row public.organization_operating_hours%rowtype;
 v_local timestamp; v_dow integer; v_prev integer; v_tz text;
begin
 select coalesce((select timezone from public.organization_operating_hours
  where organization_id=p_organization_id limit 1),'Africa/Cairo') into v_tz;
 v_local:=now() at time zone v_tz; v_dow:=extract(dow from v_local)::integer; v_prev:=(v_dow+6)%7;
 select * into v_row from public.organization_operating_hours
  where organization_id=p_organization_id and weekday=v_dow;
 if found and not v_row.is_closed then
  if v_row.closes_at>v_row.opens_at and v_local::time>=v_row.opens_at and v_local::time<v_row.closes_at then return true; end if;
  if v_row.closes_at<v_row.opens_at and v_local::time>=v_row.opens_at then return true; end if;
 end if;
 select * into v_row from public.organization_operating_hours
  where organization_id=p_organization_id and weekday=v_prev;
 return found and not v_row.is_closed and v_row.closes_at<v_row.opens_at and v_local::time<v_row.closes_at;
end;
$$;

create or replace function private.enforce_delivery_schedule_eligibility()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_city text; v_restaurant uuid; v_restaurant_type text;
begin
 if new.status<>'offered' then return new; end if;
 if not public.is_organization_open_now(new.provider_organization_id) then
  raise exception 'Delivery company is outside its operating hours';
 end if;
 if not public.is_courier_scheduled_now(new.provider_organization_id,new.courier_user_id) then
  raise exception 'Courier is outside the saved work shift';
 end if;
 if exists(select 1 from public.courier_leave_requests l
  where l.organization_id=new.provider_organization_id and l.courier_user_id=new.courier_user_id
   and l.status in ('approved','active') and l.starts_at<=now() and l.ends_at>now()) then
  raise exception 'Courier has an approved leave or active pause';
 end if;
 if not exists(select 1 from public.delivery_courier_presence p
  where p.organization_id=new.provider_organization_id and p.user_id=new.courier_user_id and p.is_available=true) then
  raise exception 'Courier is not currently available';
 end if;
 select r.city,r.organization_id into v_city,v_restaurant
  from public.service_requests r where r.id=new.delivery_request_id;
 if not exists(select 1 from public.delivery_coverage_areas a
  where a.organization_id=new.provider_organization_id and a.is_active
   and lower(trim(a.city))=lower(trim(coalesce(v_city,'')))) then
  raise exception 'Delivery company does not cover this city';
 end if;
 select o.account_type into v_restaurant_type from public.organizations o where o.id=v_restaurant;
 if v_restaurant_type='restaurant' and not public.is_restaurant_open_now(v_restaurant) then
  raise exception 'Restaurant is outside its delivery operating hours';
 end if;
 -- Apply the approved default commission contract on first assignment when no contract exists.
 insert into public.courier_compensation_contracts(
  organization_id,courier_user_id,pay_model,courier_share_percent,
  company_commission_percent,platform_fee_percent,base_salary_egp,approved_by
 )
 select new.provider_organization_id,new.courier_user_id,'commission',85,10,5,0,(select auth.uid())
 where not exists(select 1 from public.courier_compensation_contracts c
  where c.organization_id=new.provider_organization_id and c.courier_user_id=new.courier_user_id
   and c.is_active and c.effective_from<=now()
   and (c.effective_until is null or c.effective_until>now()))
 on conflict(organization_id,courier_user_id) where is_active=true and effective_until is null do nothing;
 return new;
end;
$$;
drop trigger if exists delivery_schedule_eligibility_before_offer on public.delivery_courier_assignments;
create trigger delivery_schedule_eligibility_before_offer
before insert or update of status,courier_user_id,provider_organization_id
on public.delivery_courier_assignments
for each row execute function private.enforce_delivery_schedule_eligibility();

revoke all on function public.get_organization_weekly_hours(uuid) from public,anon;
revoke all on function public.get_courier_weekly_hours(uuid) from public,anon;
revoke all on function public.get_restaurant_weekly_hours(uuid) from public,anon;
revoke all on function public.get_delivery_coverage_areas(uuid) from public,anon;
revoke all on function public.is_courier_scheduled_now(uuid,uuid) from public,anon;
revoke all on function public.is_restaurant_open_now(uuid) from public,anon;
grant execute on function public.get_organization_weekly_hours(uuid) to authenticated;
grant execute on function public.get_courier_weekly_hours(uuid) to authenticated;
grant execute on function public.get_restaurant_weekly_hours(uuid) to authenticated;
grant execute on function public.get_delivery_coverage_areas(uuid) to authenticated;
grant execute on function public.is_courier_scheduled_now(uuid,uuid) to authenticated;
grant execute on function public.is_restaurant_open_now(uuid) to authenticated;
