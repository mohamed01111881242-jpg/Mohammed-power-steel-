\set ON_ERROR_STOP on

do $$ begin create role authenticated nologin; exception when duplicate_object then null; end $$;
do $$ begin create role anon nologin; exception when duplicate_object then null; end $$;
create schema if not exists auth;
create schema if not exists private;
create table auth.users(id uuid primary key);
create or replace function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;

create table public.organizations(id uuid primary key,account_type text);
create table public.memberships(organization_id uuid,user_id uuid,primary key(organization_id,user_id));
create or replace function private.is_org_member(p_org uuid)
returns boolean language sql stable as $$
 select exists(select 1 from public.memberships m where m.organization_id=p_org and m.user_id=auth.uid())
$$;

create table public.platform_courier_profiles(user_id uuid primary key,approval_status text);
create table public.platform_delivery_assignments(
 id uuid primary key,courier_user_id uuid,status text,delivered_at timestamptz
);
create table public.platform_courier_wallet_ledger(
 id uuid primary key default gen_random_uuid(),courier_user_id uuid,entry_type text,
 amount_egp numeric(12,2),status text,created_at timestamptz default now()
);
create table public.platform_courier_payout_requests(
 id uuid primary key default gen_random_uuid(),courier_user_id uuid,amount_egp numeric(12,2),
 status text default 'pending'
);
create table public.delivery_courier_assignments(
 id uuid primary key,provider_organization_id uuid,courier_user_id uuid,status text,delivered_at timestamptz
);
create table public.courier_wallet_ledger(
 id uuid primary key default gen_random_uuid(),organization_id uuid,courier_user_id uuid,
 entry_type text,amount_egp numeric(12,2),status text,created_at timestamptz default now()
);
create table public.courier_incentive_campaigns(
 id uuid primary key,organization_id uuid,name text,starts_at timestamptz,ends_at timestamptz,
 target_completed_deliveries integer,reward_egp numeric(12,2),is_active boolean
);

\i supabase/migrations/20270101110000_courier_income_forecast_and_payout_lock.sql

insert into auth.users values
 ('00000000-0000-4000-8000-000000000001'),
 ('00000000-0000-4000-8000-000000000002');
insert into public.platform_courier_profiles values
 ('00000000-0000-4000-8000-000000000001','approved');
insert into public.organizations values
 ('10000000-0000-4000-8000-000000000001','delivery_company');
insert into public.memberships values
 ('10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002');

insert into public.platform_courier_wallet_ledger(courier_user_id,entry_type,amount_egp,status)
values
 ('00000000-0000-4000-8000-000000000001','earning',10,'approved'),
 ('00000000-0000-4000-8000-000000000001','earning',10,'approved'),
 ('00000000-0000-4000-8000-000000000001','earning',10,'approved'),
 ('00000000-0000-4000-8000-000000000001','deduction',5,'approved'),
 ('00000000-0000-4000-8000-000000000001','earning',50,'pending');

insert into public.platform_delivery_assignments(id,courier_user_id,status,delivered_at)
select gen_random_uuid(),'00000000-0000-4000-8000-000000000001','delivered',now()-interval '1 day'
from generate_series(1,6);

insert into public.platform_courier_wallet_ledger(courier_user_id,entry_type,amount_egp,status)
values('00000000-0000-4000-8000-000000000001','earning',100,'approved');

insert into public.delivery_courier_assignments(id,provider_organization_id,courier_user_id,status,delivered_at)
select gen_random_uuid(),'10000000-0000-4000-8000-000000000001',
 '00000000-0000-4000-8000-000000000002','delivered',now()-interval '2 days'
from generate_series(1,6);

insert into public.courier_wallet_ledger(organization_id,courier_user_id,entry_type,amount_egp,status)
values
 ('10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','earning',20,'posted'),
 ('10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','earning',20,'posted'),
 ('10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','earning',20,'posted'),
 ('10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','earning',60,'posted'),
 ('10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','earning',25,'pending_review'),
 ('10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','payout',-50,'posted');

insert into public.courier_incentive_campaigns values
 ('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001',
  'اختبار الحافز',now()-interval '3 days',now()+interval '1 day',10,50,true);

set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
do $$
declare x jsonb;
begin
 x:=public.get_my_courier_income_forecast(null);
 if x->>'source'<>'platform' then raise exception 'platform forecast source mismatch'; end if;
 if (x->>'completed_deliveries')::int<>6 then raise exception 'platform completed delivery count mismatch'; end if;
 if (x->>'historical_net_egp')::numeric<>125 then raise exception 'platform net forecast must exclude pending and deduct posted deductions'; end if;
 if (x->>'pending_egp')::numeric<>50 then raise exception 'platform pending amount should be shown separately'; end if;
 if x->>'confidence'<>'medium' then raise exception 'platform confidence tier mismatch'; end if;
 if (x->>'estimated_next_7_days_egp')::numeric<>29.19 then raise exception 'platform seven-day projection mismatch'; end if;
end $$;

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
do $$
declare x jsonb;
begin
 x:=public.get_my_courier_income_forecast('10000000-0000-4000-8000-000000000001');
 if x->>'source'<>'company' then raise exception 'company forecast source mismatch'; end if;
 if (x->>'completed_deliveries')::int<>6 then raise exception 'company completed delivery count mismatch'; end if;
 if (x->>'historical_net_egp')::numeric<>120 then raise exception 'company posted net earnings mismatch'; end if;
 if (x->>'pending_egp')::numeric<>25 then raise exception 'company pending amount should be shown separately'; end if;
 if jsonb_array_length(x->'active_campaigns')<>1 then raise exception 'active company campaign should be shown separately'; end if;
 if ((x->'active_campaigns'->0->>'completed')::int)<>6 then raise exception 'campaign progress count mismatch'; end if;
end $$;

reset role;
-- A payout reservation must be rechecked after acquiring the per-courier lock.
insert into public.platform_courier_payout_requests(courier_user_id,amount_egp,status)
values('00000000-0000-4000-8000-000000000001',100,'pending');
do $$
begin
 begin
  insert into public.platform_courier_payout_requests(courier_user_id,amount_egp,status)
  values('00000000-0000-4000-8000-000000000001',30,'pending');
  raise exception 'over-reserved concurrent payout should be rejected';
 exception when check_violation then null;
 end;
end $$;

\echo 'Courier income forecast and payout reservation tests passed.'
