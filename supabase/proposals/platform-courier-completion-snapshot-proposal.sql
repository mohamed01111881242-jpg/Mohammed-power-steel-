-- PROPOSAL ONLY — DO NOT APPLY TO PRODUCTION.
-- This is an additive, non-financial completion snapshot for Maaref platform couriers.
-- It intentionally does NOT post wallet earnings, platform share, incentive, or remittance.
-- The platform-courier compensation policy is now confirmed, but postings remain blocked until
-- the complete financial workflow can be tested against an isolated PostgreSQL database and
-- authoritative COD/payment collection state is verified.

begin;

alter table public.platform_delivery_assignments
  add column if not exists delivery_route_quote_id uuid,
  add column if not exists quoted_delivery_fee_egp numeric(12,2),
  add column if not exists quoted_road_distance_km numeric(10,2),
  add column if not exists quoted_pricing_rule_id uuid,
  add column if not exists route_quote_created_at timestamptz,
  add column if not exists route_quote_expires_at timestamptz,
  add column if not exists route_quote_valid_at_assignment boolean;

do $constraints$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.platform_delivery_assignments'::regclass
      and conname='platform_delivery_assignment_quoted_fee_nonnegative'
  ) then
    alter table public.platform_delivery_assignments
      add constraint platform_delivery_assignment_quoted_fee_nonnegative
      check (quoted_delivery_fee_egp is null or quoted_delivery_fee_egp >= 0);
  end if;
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.platform_delivery_assignments'::regclass
      and conname='platform_delivery_assignment_quoted_distance_positive'
  ) then
    alter table public.platform_delivery_assignments
      add constraint platform_delivery_assignment_quoted_distance_positive
      check (quoted_road_distance_km is null or quoted_road_distance_km > 0);
  end if;
end
$constraints$;

create or replace function private.snapshot_platform_courier_route_quote()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
begin
  select q.id,q.delivery_fee_egp,q.road_distance_km,q.pricing_rule_id,
         q.quote_created_at,q.quote_expires_at,(q.quote_expires_at>now())
    into new.delivery_route_quote_id,new.quoted_delivery_fee_egp,
         new.quoted_road_distance_km,new.quoted_pricing_rule_id,
         new.route_quote_created_at,new.route_quote_expires_at,
         new.route_quote_valid_at_assignment
  from public.delivery_route_quotes q
  where q.delivery_request_id=new.delivery_request_id
    and q.organization_id is null
  order by q.quote_created_at desc
  limit 1;

  return new;
end
$function$;

revoke all on function private.snapshot_platform_courier_route_quote() from public,anon,authenticated;

drop trigger if exists trg_snapshot_platform_courier_route_quote
  on public.platform_delivery_assignments;
create trigger trg_snapshot_platform_courier_route_quote
before insert on public.platform_delivery_assignments
for each row execute function private.snapshot_platform_courier_route_quote();

create or replace function private.prevent_platform_courier_quote_snapshot_change()
returns trigger
language plpgsql
set search_path=''
as $function$
begin
  if old.delivery_route_quote_id is distinct from new.delivery_route_quote_id
     or old.quoted_delivery_fee_egp is distinct from new.quoted_delivery_fee_egp
     or old.quoted_road_distance_km is distinct from new.quoted_road_distance_km
     or old.quoted_pricing_rule_id is distinct from new.quoted_pricing_rule_id
     or old.route_quote_created_at is distinct from new.route_quote_created_at
     or old.route_quote_expires_at is distinct from new.route_quote_expires_at
     or old.route_quote_valid_at_assignment is distinct from new.route_quote_valid_at_assignment then
    raise exception 'Platform courier route quote snapshot is immutable';
  end if;
  return new;
end
$function$;

revoke all on function private.prevent_platform_courier_quote_snapshot_change() from public,anon,authenticated;

drop trigger if exists trg_prevent_platform_courier_quote_snapshot_change
  on public.platform_delivery_assignments;
create trigger trg_prevent_platform_courier_quote_snapshot_change
before update of delivery_route_quote_id,quoted_delivery_fee_egp,quoted_road_distance_km,
  quoted_pricing_rule_id,route_quote_created_at,route_quote_expires_at,
  route_quote_valid_at_assignment
on public.platform_delivery_assignments
for each row execute function private.prevent_platform_courier_quote_snapshot_change();

create table if not exists public.platform_courier_delivery_completion_facts (
  id uuid primary key default gen_random_uuid(),
  assignment_id uuid not null unique
    references public.platform_delivery_assignments(id) on delete restrict,
  delivery_request_id uuid not null unique
    references public.service_requests(id) on delete restrict,
  courier_user_id uuid not null references auth.users(id) on delete restrict,
  route_quote_id uuid,
  pricing_rule_id uuid,
  gross_delivery_fee_egp numeric(12,2),
  road_distance_km numeric(10,2),
  route_quote_created_at timestamptz,
  route_quote_expires_at timestamptz,
  route_quote_valid_at_assignment boolean,
  snapshot_status text not null
    check (snapshot_status in ('awaiting_financial_ledger_validation','missing_route_quote','quote_expired_at_assignment')),
  completed_at timestamptz not null,
  created_at timestamptz not null default now(),
  check (gross_delivery_fee_egp is null or gross_delivery_fee_egp >= 0),
  check (road_distance_km is null or road_distance_km > 0)
);

create index if not exists platform_courier_completion_facts_courier_idx
  on public.platform_courier_delivery_completion_facts(courier_user_id,completed_at desc);

alter table public.platform_courier_delivery_completion_facts enable row level security;
revoke all on public.platform_courier_delivery_completion_facts from public,anon,authenticated;

comment on table public.platform_courier_delivery_completion_facts is
  'Immutable operational snapshot for a completed Maaref platform-courier delivery. Not a wallet or payout ledger.';

create or replace function private.prevent_platform_courier_completion_fact_mutation()
returns trigger
language plpgsql
set search_path=''
as $function$
begin
  raise exception 'Platform courier completion facts are immutable; use a separately approved reversal event';
end
$function$;

revoke all on function private.prevent_platform_courier_completion_fact_mutation() from public,anon,authenticated;

drop trigger if exists trg_prevent_platform_courier_completion_fact_mutation
  on public.platform_courier_delivery_completion_facts;
create trigger trg_prevent_platform_courier_completion_fact_mutation
before update or delete on public.platform_courier_delivery_completion_facts
for each row execute function private.prevent_platform_courier_completion_fact_mutation();

create or replace function private.capture_platform_courier_delivery_completion()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_status text;
begin
  if old.status is not distinct from new.status or new.status<>'delivered' then
    return new;
  end if;

  v_status:=case
    when new.delivery_route_quote_id is null or new.quoted_delivery_fee_egp is null
      then 'missing_route_quote'
    when new.route_quote_valid_at_assignment is false
      then 'quote_expired_at_assignment'
    else 'awaiting_financial_ledger_validation'
  end;

  insert into public.platform_courier_delivery_completion_facts(
    assignment_id,delivery_request_id,courier_user_id,route_quote_id,pricing_rule_id,
    gross_delivery_fee_egp,road_distance_km,route_quote_created_at,route_quote_expires_at,
    route_quote_valid_at_assignment,snapshot_status,completed_at
  ) values (
    new.id,new.delivery_request_id,new.courier_user_id,new.delivery_route_quote_id,
    new.quoted_pricing_rule_id,new.quoted_delivery_fee_egp,new.quoted_road_distance_km,
    new.route_quote_created_at,new.route_quote_expires_at,new.route_quote_valid_at_assignment,
    v_status,coalesce(new.delivered_at,now())
  )
  on conflict do nothing;

  return new;
end
$function$;

revoke all on function private.capture_platform_courier_delivery_completion() from public,anon,authenticated;

drop trigger if exists trg_capture_platform_courier_delivery_completion
  on public.platform_delivery_assignments;
create trigger trg_capture_platform_courier_delivery_completion
after update of status on public.platform_delivery_assignments
for each row
when (old.status is distinct from new.status and new.status='delivered')
execute function private.capture_platform_courier_delivery_completion();

commit;
