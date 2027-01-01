-- Courier operating hours, coverage, compensation contracts, and delivery-fee settlement.
-- Additive foundation. Apply only after reviewing the existing courier migrations.

-- Explicit delivery-fee basis; NULL means the delivery has not been priced yet.
alter table public.service_requests add column if not exists delivery_fee_egp numeric(12,2);
do $$ begin
 if not exists(select 1 from pg_constraint where conname='service_requests_delivery_fee_nonnegative') then
  alter table public.service_requests add constraint service_requests_delivery_fee_nonnegative
   check(delivery_fee_egp is null or delivery_fee_egp>=0);
 end if;
end $$;

create table if not exists public.organization_operating_hours (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id) on delete cascade,
 weekday smallint not null check (weekday between 0 and 6),
 opens_at time not null,
 closes_at time not null,
 is_closed boolean not null default false,
 timezone text not null default 'Africa/Cairo',
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(organization_id,weekday),
 check(is_closed or opens_at <> closes_at)
);
create index if not exists organization_hours_lookup_idx
 on public.organization_operating_hours(organization_id,weekday);

create table if not exists public.courier_operating_hours (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id) on delete cascade,
 courier_user_id uuid not null references auth.users(id) on delete cascade,
 weekday smallint not null check (weekday between 0 and 6),
 opens_at time not null,
 closes_at time not null,
 is_off boolean not null default false,
 timezone text not null default 'Africa/Cairo',
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(organization_id,courier_user_id,weekday),
 check(is_off or opens_at <> closes_at),
 foreign key(organization_id,courier_user_id)
  references public.memberships(organization_id,user_id) on delete cascade
);
create index if not exists courier_hours_lookup_idx
 on public.courier_operating_hours(organization_id,courier_user_id,weekday);

create table if not exists public.restaurant_operating_hours (
 id uuid primary key default gen_random_uuid(),
 restaurant_organization_id uuid not null references public.organizations(id) on delete cascade,
 weekday smallint not null check (weekday between 0 and 6),
 opens_at time not null,
 closes_at time not null,
 is_closed boolean not null default false,
 timezone text not null default 'Africa/Cairo',
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(restaurant_organization_id,weekday),
 check(is_closed or opens_at <> closes_at)
);

-- Date-specific overrides take precedence over weekly hours (holiday, extra shift, closure).
create table if not exists public.operating_hour_exceptions (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id) on delete cascade,
 exception_date date not null,
 opens_at time,
 closes_at time,
 is_closed boolean not null default false,
 note text,
 created_at timestamptz not null default now(),
 unique(organization_id,exception_date),
 check(is_closed or (opens_at is not null and closes_at is not null and opens_at <> closes_at))
);

create table if not exists public.delivery_coverage_areas (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id) on delete cascade,
 city text not null,
 area text not null default '',
 is_active boolean not null default true,
 max_concurrent_deliveries integer check(max_concurrent_deliveries is null or max_concurrent_deliveries>0),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(organization_id,city,area)
);
create index if not exists delivery_coverage_active_idx
 on public.delivery_coverage_areas(organization_id,lower(city),lower(area))
 where is_active=true;

-- One effective courier pay contract per company/courier at a time.
create table if not exists public.courier_compensation_contracts (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id) on delete cascade,
 courier_user_id uuid not null references auth.users(id) on delete cascade,
 pay_model text not null check(pay_model in ('commission','salary','hybrid')),
 courier_share_percent numeric(5,2) not null default 85
  check(courier_share_percent between 0 and 100),
 company_commission_percent numeric(5,2) not null default 10
  check(company_commission_percent between 0 and 100),
 platform_fee_percent numeric(5,2) not null default 5
  check(platform_fee_percent between 0 and 100),
 base_salary_egp numeric(12,2) not null default 0 check(base_salary_egp>=0),
 effective_from timestamptz not null default now(),
 effective_until timestamptz,
 is_active boolean not null default true,
 approved_by uuid references auth.users(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 foreign key(organization_id,courier_user_id)
  references public.memberships(organization_id,user_id) on delete cascade,
 check(effective_until is null or effective_until>effective_from),
 check(courier_share_percent+company_commission_percent+platform_fee_percent=100),
 check((pay_model='salary' and base_salary_egp>0 and courier_share_percent=0)
    or (pay_model='commission' and base_salary_egp=0)
    or (pay_model='hybrid' and base_salary_egp>0))
);
create unique index if not exists courier_comp_contract_one_active_idx
 on public.courier_compensation_contracts(organization_id,courier_user_id)
 where is_active=true and effective_until is null;
create index if not exists courier_comp_contract_effective_idx
 on public.courier_compensation_contracts(organization_id,courier_user_id,effective_from desc);

-- Delivery fee only; food value, tips, taxes, and payment-gateway charges are excluded.
-- This is the immutable calculation snapshot for each successfully completed delivery.
create table if not exists public.delivery_fee_settlements (
 id uuid primary key default gen_random_uuid(),
 delivery_request_id uuid not null unique references public.service_requests(id) on delete restrict,
 assignment_id uuid not null references public.delivery_courier_assignments(id) on delete restrict,
 organization_id uuid not null references public.organizations(id) on delete restrict,
 courier_user_id uuid not null references auth.users(id) on delete restrict,
 delivery_fee_egp numeric(12,2) not null check(delivery_fee_egp>=0),
 courier_share_percent numeric(5,2) not null,
 company_commission_percent numeric(5,2) not null,
 platform_fee_percent numeric(5,2) not null,
 courier_amount_egp numeric(12,2) not null,
 company_amount_egp numeric(12,2) not null,
 platform_amount_egp numeric(12,2) not null,
 pay_model text not null check(pay_model in ('commission','salary','hybrid')),
 contract_id uuid references public.courier_compensation_contracts(id) on delete restrict,
 status text not null default 'pending_review' check(status in ('pending_review','posted','disputed','reversed')),
 created_at timestamptz not null default now(),
 reviewed_by uuid references auth.users(id),
 reviewed_at timestamptz,
 check(round(courier_amount_egp+company_amount_egp+platform_amount_egp,2)=round(delivery_fee_egp,2))
);
create index if not exists delivery_fee_settlements_org_idx
 on public.delivery_fee_settlements(organization_id,created_at desc);
create index if not exists delivery_fee_settlements_courier_idx
 on public.delivery_fee_settlements(courier_user_id,created_at desc);

-- All new financial/scheduling tables are accessed through reviewed RPCs or service-role workflows.
do $$
declare t text;
begin
 foreach t in array array[
  'organization_operating_hours','courier_operating_hours','restaurant_operating_hours',
  'operating_hour_exceptions','delivery_coverage_areas',
  'courier_compensation_contracts','delivery_fee_settlements'
 ] loop
  execute format('alter table public.%I enable row level security',t);
  execute format('revoke all on public.%I from public,anon,authenticated',t);
 end loop;
end $$;

-- Seed the approved commission split as a company/courier contract only when a
-- contract is explicitly created by the company manager. No historical orders are backfilled.
create or replace function public.create_courier_compensation_contract(
 p_organization_id uuid,
 p_courier_user_id uuid,
 p_pay_model text default 'commission',
 p_courier_share_percent numeric default 85,
 p_company_commission_percent numeric default 10,
 p_platform_fee_percent numeric default 5,
 p_base_salary_egp numeric default 0
)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid;
begin
 if not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
  raise exception 'Company manager access required' using errcode='42501';
 end if;
 if not exists(select 1 from public.organizations where id=p_organization_id and account_type='delivery_company')
  or not exists(select 1 from public.memberships where organization_id=p_organization_id and user_id=p_courier_user_id) then
  raise exception 'A valid courier member of this delivery company is required';
 end if;
 if (p_platform_fee_percent<>5 and not private.is_platform_admin()) then
  raise exception 'Platform fee is controlled by Maaref; the default is 5 percent' using errcode='42501';
 end if;
 if p_pay_model not in ('commission','salary','hybrid')
  or p_courier_share_percent<0 or p_company_commission_percent<0 or p_platform_fee_percent<0
  or round(p_courier_share_percent+p_company_commission_percent+p_platform_fee_percent,2)<>100
  or coalesce(p_base_salary_egp,0)<0
  or (p_pay_model='salary' and (p_base_salary_egp<=0 or p_courier_share_percent<>0))
  or (p_pay_model='commission' and coalesce(p_base_salary_egp,0)<>0)
  or (p_pay_model='hybrid' and coalesce(p_base_salary_egp,0)<=0) then
  raise exception 'Invalid compensation contract or percentage split';
 end if;
 update public.courier_compensation_contracts
  set is_active=false,effective_until=now(),updated_at=now()
  where organization_id=p_organization_id and courier_user_id=p_courier_user_id
   and is_active=true and effective_until is null;
 insert into public.courier_compensation_contracts(
  organization_id,courier_user_id,pay_model,courier_share_percent,
  company_commission_percent,platform_fee_percent,base_salary_egp,approved_by
 ) values(
  p_organization_id,p_courier_user_id,p_pay_model,p_courier_share_percent,
  p_company_commission_percent,p_platform_fee_percent,coalesce(p_base_salary_egp,0),(select auth.uid())
 ) returning id into v_id;
 return v_id;
end;
$$;
revoke all on function public.create_courier_compensation_contract(uuid,uuid,text,numeric,numeric,numeric,numeric) from public,anon;
grant execute on function public.create_courier_compensation_contract(uuid,uuid,text,numeric,numeric,numeric,numeric) to authenticated;

-- A delivered assignment snapshots the active contract and exact fee split.
-- The fee is read from the explicit service_requests.delivery_fee_egp field if present;
-- this function intentionally fails closed if the schema has not added that field.
create or replace function private.snapshot_delivery_fee_settlement()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_contract public.courier_compensation_contracts%rowtype;
 v_fee numeric(12,2); v_courier_pct numeric(5,2); v_company_pct numeric(5,2); v_platform_pct numeric(5,2);
 v_courier_amount numeric(12,2); v_company_amount numeric(12,2); v_platform_amount numeric(12,2);
begin
 if new.status='delivered' and old.status is distinct from new.status then
  select coalesce(r.delivery_fee_egp,o.price) into v_fee
   from public.service_requests r
   left join public.offers o on o.request_id=r.id and o.provider_organization_id=new.provider_organization_id and o.status='accepted'
   where r.id=new.delivery_request_id;
  if v_fee is null or v_fee<0 then
   raise exception 'Set a valid delivery_fee_egp before completing the delivery';
  end if;
  select * into v_contract from public.courier_compensation_contracts c
   where c.organization_id=new.provider_organization_id and c.courier_user_id=new.courier_user_id
    and c.is_active and c.effective_from<=now()
    and (c.effective_until is null or c.effective_until>now())
   order by c.effective_from desc limit 1;
  if v_contract.id is null then
   raise exception 'An active courier compensation contract is required';
  end if;
  v_courier_pct:=v_contract.courier_share_percent;
  v_company_pct:=v_contract.company_commission_percent;
  v_platform_pct:=v_contract.platform_fee_percent;
  v_courier_amount:=round(v_fee*v_courier_pct/100,2);
  v_company_amount:=round(v_fee*v_company_pct/100,2);
  v_platform_amount:=v_fee-v_courier_amount-v_company_amount;
  insert into public.delivery_fee_settlements(
   delivery_request_id,assignment_id,organization_id,courier_user_id,delivery_fee_egp,
   courier_share_percent,company_commission_percent,platform_fee_percent,
   courier_amount_egp,company_amount_egp,platform_amount_egp,pay_model,contract_id
  ) values(
   new.delivery_request_id,new.id,new.provider_organization_id,new.courier_user_id,v_fee,
   v_courier_pct,v_company_pct,v_platform_pct,
   v_courier_amount,v_company_amount,v_platform_amount,v_contract.pay_model,v_contract.id
  ) on conflict(delivery_request_id) do nothing;
  if v_courier_amount>0 then
   insert into public.courier_wallet_ledger(
    organization_id,courier_user_id,delivery_request_id,entry_type,amount_egp,status,
    description,idempotency_key,created_by
   ) values(
    new.provider_organization_id,new.courier_user_id,new.delivery_request_id,'earning',
    v_courier_amount,'pending_review','حصة المندوب من أجرة توصيل مكتملة',
    'delivery-earning:'||new.delivery_request_id::text,new.assigned_by
   ) on conflict(organization_id,idempotency_key) do nothing;
  end if;
 end if;
 return new;
end;
$$;
drop trigger if exists delivery_fee_settlement_after_delivered on public.delivery_courier_assignments;
create trigger delivery_fee_settlement_after_delivered
after update of status on public.delivery_courier_assignments
for each row execute function private.snapshot_delivery_fee_settlement();

-- A read-only status helper used by matching engines; hours are evaluated in the
-- configured timezone and overnight shifts are supported.
create or replace function public.is_organization_open_now(p_organization_id uuid)
returns boolean language plpgsql stable security definer set search_path=''
as $$
declare v_tz text; v_local timestamp; v_weekday integer; v_open time; v_close time; v_closed boolean;
begin
 select coalesce((select timezone from public.organization_operating_hours
   where organization_id=p_organization_id limit 1),'Africa/Cairo') into v_tz;
 v_local:=now() at time zone v_tz;
 v_weekday:=extract(dow from v_local)::integer;
 select opens_at,closes_at,is_closed into v_open,v_close,v_closed
  from public.organization_operating_hours
  where organization_id=p_organization_id and weekday=v_weekday;
 if not found or v_closed then return false; end if;
 if v_close>v_open then return v_local::time>=v_open and v_local::time<v_close;
 else return v_local::time>=v_open or v_local::time<v_close; end if;
end;
$$;
revoke all on function public.is_organization_open_now(uuid) from public,anon;
grant execute on function public.is_organization_open_now(uuid) to authenticated;



-- Atomic weekly-hours editors. The JSON payload is an array of up to seven weekday rows:
-- [{"weekday":0,"opens_at":"09:00","closes_at":"22:00","is_closed":false,"timezone":"Africa/Cairo"}]
create or replace function public.save_organization_weekly_hours(
 p_organization_id uuid,p_hours jsonb
)
returns integer language plpgsql security definer set search_path=''
as $$
declare v_count integer;
begin
 if not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
  raise exception 'Organization manager access required' using errcode='42501';
 end if;
 if p_hours is null or jsonb_typeof(p_hours)<>'array' or jsonb_array_length(p_hours)>7 then
  raise exception 'Hours must be an array with at most seven weekdays';
 end if;
 if exists(select 1 from jsonb_array_elements(p_hours) x
  where (x->>'weekday') is null or (x->>'weekday')::integer not between 0 and 6
   or coalesce((x->>'is_closed')::boolean,false)=false
    and ((x->>'opens_at') is null or (x->>'closes_at') is null
      or (x->>'opens_at')::time=(x->>'closes_at')::time)) then
  raise exception 'Invalid weekly hours row';
 end if;
 if (select count(*) from jsonb_array_elements(p_hours) x)
  <> (select count(distinct (x->>'weekday')::integer) from jsonb_array_elements(p_hours) x) then
  raise exception 'Duplicate weekday';
 end if;
 delete from public.organization_operating_hours where organization_id=p_organization_id;
 insert into public.organization_operating_hours(
  organization_id,weekday,opens_at,closes_at,is_closed,timezone
 )
 select p_organization_id,(x->>'weekday')::smallint,
  coalesce((x->>'opens_at')::time,'00:00'::time),
  coalesce((x->>'closes_at')::time,'00:00'::time),
  coalesce((x->>'is_closed')::boolean,false),
  coalesce(nullif(x->>'timezone',''),'Africa/Cairo')
 from jsonb_array_elements(p_hours) x;
 get diagnostics v_count=row_count;
 return v_count;
end;
$$;

create or replace function public.save_courier_weekly_hours(
 p_organization_id uuid,p_hours jsonb
)
returns integer language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=(select auth.uid()); v_count integer;
begin
 if v_user is null or not private.is_org_member(p_organization_id)
  or not exists(select 1 from public.organizations where id=p_organization_id and account_type='delivery_company') then
  raise exception 'Courier company membership required' using errcode='42501';
 end if;
 if jsonb_typeof(p_hours)<>'array' or jsonb_array_length(p_hours)>7 then
  raise exception 'Hours must be an array with at most seven weekdays';
 end if;
 if exists(select 1 from jsonb_array_elements(p_hours) x
  where (x->>'weekday') is null or (x->>'weekday')::integer not between 0 and 6
   or coalesce((x->>'is_off')::boolean,false)=false
    and ((x->>'opens_at') is null or (x->>'closes_at') is null
      or (x->>'opens_at')::time=(x->>'closes_at')::time)) then
  raise exception 'Invalid courier weekly hours row';
 end if;
 if (select count(*) from jsonb_array_elements(p_hours) x)
  <> (select count(distinct (x->>'weekday')::integer) from jsonb_array_elements(p_hours) x) then
  raise exception 'Duplicate weekday';
 end if;
 delete from public.courier_operating_hours
  where organization_id=p_organization_id and courier_user_id=v_user;
 insert into public.courier_operating_hours(
  organization_id,courier_user_id,weekday,opens_at,closes_at,is_off,timezone
 )
 select p_organization_id,v_user,(x->>'weekday')::smallint,
  coalesce((x->>'opens_at')::time,'00:00'::time),
  coalesce((x->>'closes_at')::time,'00:00'::time),
  coalesce((x->>'is_off')::boolean,false),
  coalesce(nullif(x->>'timezone',''),'Africa/Cairo')
 from jsonb_array_elements(p_hours) x;
 get diagnostics v_count=row_count;
 return v_count;
end;
$$;

create or replace function public.save_restaurant_weekly_hours(
 p_restaurant_organization_id uuid,p_hours jsonb
)
returns integer language plpgsql security definer set search_path=''
as $$
declare v_count integer;
begin
 if not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])
  or not exists(select 1 from public.organizations
   where id=p_restaurant_organization_id and account_type='restaurant') then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;
 if jsonb_typeof(p_hours)<>'array' or jsonb_array_length(p_hours)>7 then
  raise exception 'Hours must be an array with at most seven weekdays';
 end if;
 if exists(select 1 from jsonb_array_elements(p_hours) x
  where (x->>'weekday') is null or (x->>'weekday')::integer not between 0 and 6
   or coalesce((x->>'is_closed')::boolean,false)=false
    and ((x->>'opens_at') is null or (x->>'closes_at') is null
      or (x->>'opens_at')::time=(x->>'closes_at')::time)) then
  raise exception 'Invalid restaurant weekly hours row';
 end if;
 if (select count(*) from jsonb_array_elements(p_hours) x)
  <> (select count(distinct (x->>'weekday')::integer) from jsonb_array_elements(p_hours) x) then
  raise exception 'Duplicate weekday';
 end if;
 delete from public.restaurant_operating_hours
  where restaurant_organization_id=p_restaurant_organization_id;
 insert into public.restaurant_operating_hours(
  restaurant_organization_id,weekday,opens_at,closes_at,is_closed,timezone
 )
 select p_restaurant_organization_id,(x->>'weekday')::smallint,
  coalesce((x->>'opens_at')::time,'00:00'::time),
  coalesce((x->>'closes_at')::time,'00:00'::time),
  coalesce((x->>'is_closed')::boolean,false),
  coalesce(nullif(x->>'timezone',''),'Africa/Cairo')
 from jsonb_array_elements(p_hours) x;
 get diagnostics v_count=row_count;
 return v_count;
end;
$$;

create or replace function public.save_delivery_coverage_areas(
 p_organization_id uuid,p_areas jsonb
)
returns integer language plpgsql security definer set search_path=''
as $$
declare v_count integer;
begin
 if not private.has_org_role(p_organization_id,array['owner','admin','manager'])
  or not exists(select 1 from public.organizations where id=p_organization_id and account_type='delivery_company') then
  raise exception 'Delivery company manager access required' using errcode='42501';
 end if;
 if p_areas is null or jsonb_typeof(p_areas)<>'array' or jsonb_array_length(p_areas)>300 then
  raise exception 'Coverage areas must be an array of at most 300 entries';
 end if;
 if exists(select 1 from jsonb_array_elements(p_areas) x
  where nullif(trim(x->>'city'),'') is null
   or coalesce((x->>'max_concurrent_deliveries')::integer,1)<=0) then
  raise exception 'Each coverage area needs a city and a positive capacity';
 end if;
 delete from public.delivery_coverage_areas where organization_id=p_organization_id;
 insert into public.delivery_coverage_areas(
  organization_id,city,area,is_active,max_concurrent_deliveries
 )
 select p_organization_id,trim(x->>'city'),coalesce(trim(x->>'area'),''),
  coalesce((x->>'is_active')::boolean,true),
  nullif(x->>'max_concurrent_deliveries','')::integer
 from jsonb_array_elements(p_areas) x;
 get diagnostics v_count=row_count;
 return v_count;
end;
$$;

revoke all on function public.save_organization_weekly_hours(uuid,jsonb) from public,anon;
revoke all on function public.save_courier_weekly_hours(uuid,jsonb) from public,anon;
revoke all on function public.save_restaurant_weekly_hours(uuid,jsonb) from public,anon;
revoke all on function public.save_delivery_coverage_areas(uuid,jsonb) from public,anon;
grant execute on function public.save_organization_weekly_hours(uuid,jsonb) to authenticated;
grant execute on function public.save_courier_weekly_hours(uuid,jsonb) to authenticated;
grant execute on function public.save_restaurant_weekly_hours(uuid,jsonb) to authenticated;
grant execute on function public.save_delivery_coverage_areas(uuid,jsonb) to authenticated;

