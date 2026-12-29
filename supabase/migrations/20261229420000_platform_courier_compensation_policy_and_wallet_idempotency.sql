-- Owner-controlled, versioned compensation for Maaref's own platform couriers.
-- No default percentage is seeded; direct-courier restaurant collection fails closed
-- until the owner creates and explicitly activates a split.
create table if not exists public.platform_courier_compensation_policies (
  id uuid primary key default gen_random_uuid(),
  policy_name text not null check(length(trim(policy_name)) between 3 and 100),
  policy_version integer not null check(policy_version>0),
  courier_share_percent numeric(5,2) not null check(courier_share_percent between 0 and 100),
  platform_fee_percent numeric(5,2) not null check(platform_fee_percent between 0 and 100),
  is_active boolean not null default false,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  unique(policy_name,policy_version),
  check(round(courier_share_percent+platform_fee_percent,2)=100)
);
create unique index if not exists platform_courier_compensation_one_active_idx
  on public.platform_courier_compensation_policies(is_active) where is_active=true;
alter table public.platform_courier_compensation_policies enable row level security;
revoke all on public.platform_courier_compensation_policies from public,anon,authenticated;

create or replace function private.guard_platform_courier_compensation_policy()
returns trigger language plpgsql set search_path=''
as $function$
begin
  if tg_op='DELETE' then
    raise exception 'Compensation policy versions cannot be deleted';
  end if;
  if new.policy_name is distinct from old.policy_name
     or new.policy_version is distinct from old.policy_version
     or new.courier_share_percent is distinct from old.courier_share_percent
     or new.platform_fee_percent is distinct from old.platform_fee_percent
     or new.created_by is distinct from old.created_by
     or new.created_at is distinct from old.created_at then
    raise exception 'Compensation policy terms are immutable';
  end if;
  return new;
end;
$function$;
drop trigger if exists platform_courier_compensation_policy_immutable
  on public.platform_courier_compensation_policies;
create trigger platform_courier_compensation_policy_immutable
  before update or delete on public.platform_courier_compensation_policies
  for each row execute function private.guard_platform_courier_compensation_policy();

create or replace function public.maaref_admin_create_platform_courier_compensation_policy(
  p_policy_name text,
  p_policy_version integer,
  p_courier_share_percent numeric
) returns uuid
language plpgsql security definer set search_path=''
as $function$
declare v_id uuid; v_share numeric(5,2);
begin
  if (select auth.uid()) is null or not private.is_platform_admin() then
    raise exception 'Platform administrator permission required' using errcode='42501';
  end if;
  if length(trim(coalesce(p_policy_name,''))) not between 3 and 100
     or p_policy_version is null or p_policy_version<1
     or p_courier_share_percent is null or p_courier_share_percent<0
     or p_courier_share_percent>100 then
    raise exception 'Invalid platform courier compensation policy terms' using errcode='22023';
  end if;
  v_share:=round(p_courier_share_percent,2);
  insert into public.platform_courier_compensation_policies(
    policy_name,policy_version,courier_share_percent,platform_fee_percent,is_active,created_by
  ) values(
    trim(p_policy_name),p_policy_version,v_share,round(100-v_share,2),false,(select auth.uid())
  ) returning id into v_id;
  return v_id;
end;
$function$;

create or replace function public.maaref_admin_activate_platform_courier_compensation_policy(
  p_policy_id uuid
) returns jsonb
language plpgsql security definer set search_path=''
as $function$
declare v_policy public.platform_courier_compensation_policies%rowtype;
begin
  if (select auth.uid()) is null or not private.is_platform_admin() then
    raise exception 'Platform administrator permission required' using errcode='42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('maaref-platform-courier-compensation',0));
  select * into v_policy from public.platform_courier_compensation_policies
   where id=p_policy_id for update;
  if not found then raise exception 'Compensation policy version was not found'; end if;
  update public.platform_courier_compensation_policies set is_active=false where is_active;
  update public.platform_courier_compensation_policies set is_active=true where id=p_policy_id;
  return jsonb_build_object(
    'policy_id',v_policy.id,'policy_name',v_policy.policy_name,
    'policy_version',v_policy.policy_version,
    'courier_share_percent',v_policy.courier_share_percent,
    'platform_fee_percent',v_policy.platform_fee_percent,'is_active',true
  );
end;
$function$;

create or replace function public.maaref_admin_get_platform_courier_compensation_policies()
returns table(
  policy_id uuid,policy_name text,policy_version integer,
  courier_share_percent numeric,platform_fee_percent numeric,
  is_active boolean,created_at timestamptz
)
language plpgsql stable security definer set search_path=''
as $function$
begin
  if (select auth.uid()) is null or not private.is_platform_admin() then
    raise exception 'Platform administrator permission required' using errcode='42501';
  end if;
  return query
  select p.id,p.policy_name,p.policy_version,p.courier_share_percent,
    p.platform_fee_percent,p.is_active,p.created_at
  from public.platform_courier_compensation_policies p
  order by p.created_at desc limit 100;
end;
$function$;

revoke all on function public.maaref_admin_create_platform_courier_compensation_policy(text,integer,numeric) from public,anon;
revoke all on function public.maaref_admin_activate_platform_courier_compensation_policy(uuid) from public,anon;
revoke all on function public.maaref_admin_get_platform_courier_compensation_policies() from public,anon;
grant execute on function public.maaref_admin_create_platform_courier_compensation_policy(text,integer,numeric) to authenticated;
grant execute on function public.maaref_admin_activate_platform_courier_compensation_policy(uuid) to authenticated;
grant execute on function public.maaref_admin_get_platform_courier_compensation_policies() to authenticated;

-- Add an idempotent source identity to the existing independent-courier wallet.
alter table public.platform_courier_wallet_ledger
  add column if not exists assignment_id uuid references public.platform_delivery_assignments(id) on delete restrict;
alter table public.platform_courier_wallet_ledger
  add column if not exists source_key text;
create unique index if not exists platform_courier_wallet_ledger_source_key_uidx
  on public.platform_courier_wallet_ledger(source_key) where source_key is not null;

create or replace function private.reject_platform_courier_wallet_ledger_mutation()
returns trigger language plpgsql set search_path=''
as $function$
begin
  raise exception 'Platform courier wallet ledger is append-only';
end;
$function$;
drop trigger if exists platform_courier_wallet_ledger_append_only
  on public.platform_courier_wallet_ledger;
create trigger platform_courier_wallet_ledger_append_only
  before update or delete on public.platform_courier_wallet_ledger
  for each row execute function private.reject_platform_courier_wallet_ledger_mutation();

-- Pending entries must not be withdrawable. Only approved/paid credits affect
-- available balance; pending credits are reported separately.
create or replace function public.get_my_platform_courier_wallet_summary()
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare
  v_user uuid:=(select auth.uid());
  v_credit numeric(12,2);
  v_debit numeric(12,2);
  v_pending numeric(12,2);
  v_reserved numeric(12,2);
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  select
    coalesce(sum(case when entry_type in ('earning','bonus','adjustment') and status in ('approved','paid') then amount_egp else 0 end),0),
    coalesce(sum(case when entry_type='deduction' and status in ('approved','paid') then amount_egp else 0 end),0),
    coalesce(sum(case when status='pending' then amount_egp else 0 end),0)
  into v_credit,v_debit,v_pending
  from public.platform_courier_wallet_ledger
  where courier_user_id=v_user and status in ('pending','approved','paid');
  select coalesce(sum(amount_egp),0) into v_reserved
    from public.platform_courier_payout_requests
   where courier_user_id=v_user and status in ('pending','approved','paid');
  return jsonb_build_object(
    'posted_credit',v_credit,'posted_debit',v_debit,'pending_entries',v_pending,
    'reserved_payouts',v_reserved,
    'available_balance',greatest(0,v_credit-v_debit-v_reserved)
  );
end;
$function$;
revoke all on function public.get_my_platform_courier_wallet_summary() from public,anon;
grant execute on function public.get_my_platform_courier_wallet_summary() to authenticated;

-- Store the exact compensation split beside the immutable food+delivery snapshot.
alter table public.restaurant_order_financial_snapshots
  add column if not exists compensation_policy_id uuid references public.platform_courier_compensation_policies(id) on delete restrict;
alter table public.restaurant_order_financial_snapshots
  add column if not exists compensation_policy_version integer;
alter table public.restaurant_order_financial_snapshots
  add column if not exists courier_share_percent numeric(5,2) not null default 0;
alter table public.restaurant_order_financial_snapshots
  add column if not exists company_commission_percent numeric(5,2) not null default 0;
alter table public.restaurant_order_financial_snapshots
  add column if not exists platform_fee_percent numeric(5,2) not null default 100;
alter table public.restaurant_order_financial_snapshots
  add column if not exists courier_payable_egp numeric(12,2) not null default 0;
alter table public.restaurant_order_financial_snapshots
  add column if not exists company_payable_egp numeric(12,2) not null default 0;
alter table public.restaurant_order_financial_snapshots
  add column if not exists maaref_delivery_revenue_egp numeric(12,2) not null default 0;
alter table public.restaurant_order_financial_snapshots
  add column if not exists compensation_snapshot jsonb not null default '{}'::jsonb;

do $constraints$
begin
  if not exists(select 1 from pg_constraint where conname='restaurant_order_financial_snapshots_compensation_amounts_check') then
    alter table public.restaurant_order_financial_snapshots
      add constraint restaurant_order_financial_snapshots_compensation_amounts_check
      check(round(courier_payable_egp+company_payable_egp+maaref_delivery_revenue_egp,2)=round(delivery_fee_egp,2));
  end if;
  if not exists(select 1 from pg_constraint where conname='restaurant_order_financial_snapshots_compensation_percentages_check') then
    alter table public.restaurant_order_financial_snapshots
      add constraint restaurant_order_financial_snapshots_compensation_percentages_check
      check(round(courier_share_percent+company_commission_percent+platform_fee_percent,2)=100);
  end if;
  if not exists(select 1 from pg_constraint where conname='restaurant_order_financial_snapshots_compensation_lane_check') then
    alter table public.restaurant_order_financial_snapshots
      add constraint restaurant_order_financial_snapshots_compensation_lane_check
      check(
        (courier_lane='maaref_platform_courier' and compensation_policy_id is not null
          and company_payable_egp=0 and company_commission_percent=0)
        or
        (courier_lane='delivery_company' and compensation_policy_id is null)
      );
  end if;
end;
$constraints$;

create table if not exists public.restaurant_order_compensation_ledger (
  id uuid primary key default gen_random_uuid(),
  snapshot_id uuid not null references public.restaurant_order_financial_snapshots(id) on delete restrict,
  food_order_request_id uuid not null references public.service_requests(id) on delete restrict,
  courier_lane text not null check(courier_lane in ('maaref_platform_courier','delivery_company')),
  line_type text not null check(line_type in ('courier_payable','delivery_company_share','maaref_delivery_revenue')),
  amount_egp numeric(12,2) not null check(amount_egp>=0),
  source_key text not null unique,
  terms_snapshot jsonb not null,
  created_at timestamptz not null default now(),
  unique(snapshot_id,line_type)
);
alter table public.restaurant_order_compensation_ledger enable row level security;
revoke all on public.restaurant_order_compensation_ledger from public,anon,authenticated;

create or replace function private.reject_restaurant_order_compensation_ledger_mutation()
returns trigger language plpgsql set search_path=''
as $function$
begin
  raise exception 'Restaurant order compensation ledger is append-only';
end;
$function$;
drop trigger if exists restaurant_order_compensation_ledger_append_only
  on public.restaurant_order_compensation_ledger;
create trigger restaurant_order_compensation_ledger_append_only
  before update or delete on public.restaurant_order_compensation_ledger
  for each row execute function private.reject_restaurant_order_compensation_ledger_mutation();

create or replace function private.snapshot_restaurant_order_compensation()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare
  v_policy public.platform_courier_compensation_policies%rowtype;
  v_settlement public.delivery_fee_settlements%rowtype;
  v_existing public.restaurant_order_financial_snapshots%rowtype;
begin
  -- A retry must reuse the exact historical split even if the owner has since
  -- deactivated or replaced the active policy. Snapshot rows are immutable.
  select * into v_existing
    from public.restaurant_order_financial_snapshots
   where food_order_request_id=new.food_order_request_id;
  if found then
    new.compensation_policy_id:=v_existing.compensation_policy_id;
    new.compensation_policy_version:=v_existing.compensation_policy_version;
    new.courier_share_percent:=v_existing.courier_share_percent;
    new.company_commission_percent:=v_existing.company_commission_percent;
    new.platform_fee_percent:=v_existing.platform_fee_percent;
    new.courier_payable_egp:=v_existing.courier_payable_egp;
    new.company_payable_egp:=v_existing.company_payable_egp;
    new.maaref_delivery_revenue_egp:=v_existing.maaref_delivery_revenue_egp;
    new.compensation_snapshot:=v_existing.compensation_snapshot;
    new.calculation_snapshot:=coalesce(new.calculation_snapshot,'{}'::jsonb)
      ||jsonb_build_object('compensation',new.compensation_snapshot);
    return new;
  end if;

  if new.courier_lane='maaref_platform_courier' then
    select * into v_policy from public.platform_courier_compensation_policies
     where is_active for share;
    if not found then
      raise exception 'لا توجد سياسة نشطة لتوزيع أجرة مندوب معارف؛ يلزم اعتماد نسبة من لوحة المالك';
    end if;
    new.compensation_policy_id:=v_policy.id;
    new.compensation_policy_version:=v_policy.policy_version;
    new.courier_share_percent:=v_policy.courier_share_percent;
    new.company_commission_percent:=0;
    new.platform_fee_percent:=v_policy.platform_fee_percent;
    new.courier_payable_egp:=round(new.delivery_fee_egp*v_policy.courier_share_percent/100,2);
    new.company_payable_egp:=0;
    new.maaref_delivery_revenue_egp:=round(new.delivery_fee_egp-new.courier_payable_egp,2);
    new.compensation_snapshot:=jsonb_build_object(
      'source','platform_courier_compensation_policy',
      'policy_id',v_policy.id,'policy_version',v_policy.policy_version,
      'courier_share_percent',v_policy.courier_share_percent,
      'platform_fee_percent',v_policy.platform_fee_percent,
      'courier_payable_egp',new.courier_payable_egp,
      'company_payable_egp',0,
      'maaref_delivery_revenue_egp',new.maaref_delivery_revenue_egp
    );
  elsif new.courier_lane='delivery_company' then
    select * into v_settlement from public.delivery_fee_settlements
     where delivery_request_id=new.delivery_request_id
       and assignment_id=new.delivery_company_assignment_id
     for share;
    if not found or round(v_settlement.delivery_fee_egp,2)<>round(new.delivery_fee_egp,2) then
      raise exception 'The delivery-company settlement snapshot is missing or conflicts with the customer delivery fee';
    end if;
    new.compensation_policy_id:=null;
    new.compensation_policy_version:=null;
    new.courier_share_percent:=v_settlement.courier_share_percent;
    new.company_commission_percent:=v_settlement.company_commission_percent;
    new.platform_fee_percent:=v_settlement.platform_fee_percent;
    new.courier_payable_egp:=v_settlement.courier_amount_egp;
    new.company_payable_egp:=v_settlement.company_amount_egp;
    new.maaref_delivery_revenue_egp:=v_settlement.platform_amount_egp;
    new.compensation_snapshot:=jsonb_build_object(
      'source','delivery_fee_settlements',
      'settlement_id',v_settlement.id,'contract_id',v_settlement.contract_id,
      'pay_model',v_settlement.pay_model,
      'courier_share_percent',v_settlement.courier_share_percent,
      'company_commission_percent',v_settlement.company_commission_percent,
      'platform_fee_percent',v_settlement.platform_fee_percent,
      'courier_payable_egp',v_settlement.courier_amount_egp,
      'company_payable_egp',v_settlement.company_amount_egp,
      'maaref_delivery_revenue_egp',v_settlement.platform_amount_egp
    );
  else
    raise exception 'Unsupported restaurant courier compensation lane';
  end if;

  if round(new.courier_payable_egp+new.company_payable_egp+new.maaref_delivery_revenue_egp,2)
     <>round(new.delivery_fee_egp,2) then
    raise exception 'Courier, company and Maaref delivery split does not balance';
  end if;
  new.calculation_snapshot:=coalesce(new.calculation_snapshot,'{}'::jsonb)
    ||jsonb_build_object('compensation',new.compensation_snapshot);
  return new;
end;
$function$;

drop trigger if exists restaurant_order_financial_snapshot_compensation
  on public.restaurant_order_financial_snapshots;
create trigger restaurant_order_financial_snapshot_compensation
  before insert on public.restaurant_order_financial_snapshots
  for each row execute function private.snapshot_restaurant_order_compensation();

create or replace function private.post_restaurant_order_compensation_ledger()
returns trigger language plpgsql security definer set search_path=''
as $function$
begin
  insert into public.restaurant_order_compensation_ledger(
    snapshot_id,food_order_request_id,courier_lane,line_type,amount_egp,source_key,terms_snapshot
  ) values
  (new.id,new.food_order_request_id,new.courier_lane,'courier_payable',new.courier_payable_egp,
   'restaurant-order-compensation:'||new.id::text||':courier',
   jsonb_build_object('amount_egp',new.courier_payable_egp,'currency_code','EGP')),
  (new.id,new.food_order_request_id,new.courier_lane,'delivery_company_share',new.company_payable_egp,
   'restaurant-order-compensation:'||new.id::text||':company',
   jsonb_build_object('amount_egp',new.company_payable_egp,'currency_code','EGP')),
  (new.id,new.food_order_request_id,new.courier_lane,'maaref_delivery_revenue',new.maaref_delivery_revenue_egp,
   'restaurant-order-compensation:'||new.id::text||':maaref',
   jsonb_build_object('amount_egp',new.maaref_delivery_revenue_egp,'currency_code','EGP'))
  on conflict(source_key) do nothing;

  -- A completed delivery is not proof that the customer paid the combined amount.
  return new;
end;
$function$;
drop trigger if exists restaurant_order_financial_snapshot_post_compensation
  on public.restaurant_order_financial_snapshots;
create trigger restaurant_order_financial_snapshot_post_compensation
  after insert on public.restaurant_order_financial_snapshots
  for each row execute function private.post_restaurant_order_compensation_ledger();

-- The public courier wrapper returns only the assigned courier's own payable,
-- never the platform fee or delivery-company commission.
create or replace function public.maaref_create_restaurant_delivery_collection_snapshot(
  p_delivery_request_id uuid
) returns jsonb
language plpgsql security definer set search_path=''
as $function$
declare
  v_food_order_request_id uuid;
  v_snapshot public.restaurant_order_financial_snapshots%rowtype;
  v_result jsonb;
  v_collection_status text;
begin
  if (select auth.uid()) is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  if p_delivery_request_id is null then raise exception 'Delivery request id is required'; end if;
  select parent_request_id into v_food_order_request_id
    from public.service_requests
   where id=p_delivery_request_id and request_type='delivery'
   for share;
  if not found or v_food_order_request_id is null
     or not exists(select 1 from public.service_requests
       where id=v_food_order_request_id and request_type='food_order') then
    raise exception 'This delivery is not linked to a restaurant food order';
  end if;
  v_result:=public.maaref_create_restaurant_order_financial_snapshot(v_food_order_request_id);
  select * into v_snapshot from public.restaurant_order_financial_snapshots
   where food_order_request_id=v_food_order_request_id;
  if not found then raise exception 'Restaurant financial snapshot was not created'; end if;
  if v_snapshot.delivery_request_id is distinct from p_delivery_request_id then
    raise exception 'Restaurant financial snapshot delivery reference conflicts';
  end if;
  if exists(select 1 from public.restaurant_order_collection_events
    where snapshot_id=v_snapshot.id and event_type='cash_collected') then
    v_collection_status:='cash_collected';
  else
    v_collection_status:='due';
  end if;
  return jsonb_build_object(
    'snapshot_id',v_snapshot.id,'food_order_request_id',v_snapshot.food_order_request_id,
    'delivery_request_id',v_snapshot.delivery_request_id,
    'food_subtotal_egp',v_snapshot.food_subtotal_egp,
    'delivery_fee_egp',v_snapshot.delivery_fee_egp,
    'customer_collection_total_egp',v_snapshot.customer_collection_total_egp,
    'courier_payable_egp',v_snapshot.courier_payable_egp,
    'collection_status',v_collection_status,
    'replayed',coalesce((v_result->>'replayed')::boolean,false)
  );
end;
$function$;

revoke all on function public.maaref_create_restaurant_order_financial_snapshot(uuid) from public,anon,authenticated;
revoke all on function public.maaref_create_restaurant_delivery_collection_snapshot(uuid) from public,anon;
grant execute on function public.maaref_create_restaurant_delivery_collection_snapshot(uuid) to authenticated;


-- A direct-courier earning becomes withdrawable only after the assigned courier
-- records actual cash collection of the combined food + delivery amount.
create or replace function private.post_platform_courier_wallet_after_cash_collection()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare
  v_snapshot public.restaurant_order_financial_snapshots%rowtype;
  v_wallet public.platform_courier_wallet_ledger%rowtype;
begin
  if new.event_type<>'cash_collected' then return new; end if;
  select * into v_snapshot from public.restaurant_order_financial_snapshots
   where id=new.snapshot_id;
  if not found then raise exception 'Collection snapshot was not found'; end if;
  if new.amount_egp is distinct from v_snapshot.customer_collection_total_egp
     or new.food_order_request_id is distinct from v_snapshot.food_order_request_id then
    raise exception 'Cash collection amount does not match the immutable combined collection snapshot';
  end if;
  if v_snapshot.courier_lane='maaref_platform_courier' then
    insert into public.platform_courier_wallet_ledger(
      courier_user_id,delivery_request_id,assignment_id,source_key,
      entry_type,amount_egp,status,description
    ) values(
      v_snapshot.platform_courier_user_id,v_snapshot.delivery_request_id,
      v_snapshot.platform_assignment_id,
      'restaurant-order-platform-courier-earning:'||v_snapshot.food_order_request_id::text,
      'earning',v_snapshot.courier_payable_egp,'approved',
      'مستحق توصيل طلب مطعم بعد تحصيل العميل '||v_snapshot.food_order_request_id::text
    ) on conflict(source_key) do nothing;

    select * into v_wallet from public.platform_courier_wallet_ledger
     where source_key='restaurant-order-platform-courier-earning:'||v_snapshot.food_order_request_id::text;
    if not found or v_wallet.courier_user_id is distinct from v_snapshot.platform_courier_user_id
       or v_wallet.delivery_request_id is distinct from v_snapshot.delivery_request_id
       or v_wallet.assignment_id is distinct from v_snapshot.platform_assignment_id
       or round(v_wallet.amount_egp,2)<>round(v_snapshot.courier_payable_egp,2)
       or v_wallet.entry_type<>'earning' then
      raise exception 'Idempotent platform courier wallet entry conflicts with the collected restaurant snapshot';
    end if;
  end if;
  return new;
end;
$function$;
drop trigger if exists restaurant_order_platform_courier_wallet_after_cash_collection
  on public.restaurant_order_collection_events;
create trigger restaurant_order_platform_courier_wallet_after_cash_collection
  after insert on public.restaurant_order_collection_events
  for each row execute function private.post_platform_courier_wallet_after_cash_collection();

comment on table public.platform_courier_compensation_policies is
  'Owner-managed immutable versioned percentage split for Maaref platform couriers; intentionally has no default policy.';
comment on table public.restaurant_order_compensation_ledger is
  'Append-only balanced breakdown of restaurant delivery fee into courier payable, delivery-company share and Maaref revenue.';
