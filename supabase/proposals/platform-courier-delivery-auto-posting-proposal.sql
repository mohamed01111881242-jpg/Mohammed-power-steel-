-- PROPOSAL ONLY. Do not apply to production or move into supabase/migrations.
-- Platform-courier entitlement posting is triggered by the authoritative delivered transition.
-- This intentionally leaves courier-to-Maaref cash remittance pending until COD/payment
-- collection is authoritatively captured by checkout and reconciled.

begin;

alter table public.platform_courier_wallet_ledger
  add column if not exists source_assignment_id uuid
    references public.platform_delivery_assignments(id) on delete restrict,
  add column if not exists idempotency_key text;

create unique index if not exists platform_courier_wallet_ledger_idempotency_uidx
  on public.platform_courier_wallet_ledger(idempotency_key)
  where idempotency_key is not null;

create table if not exists public.platform_courier_delivery_financial_postings (
  id uuid primary key default gen_random_uuid(),
  assignment_id uuid not null unique
    references public.platform_delivery_assignments(id) on delete restrict,
  delivery_request_id uuid not null
    references public.service_requests(id) on delete restrict,
  courier_user_id uuid not null references auth.users(id) on delete restrict,
  gross_delivery_fee_piasters bigint,
  maaref_share_piasters bigint,
  courier_earning_piasters bigint,
  completion_bonus_piasters bigint,
  posting_status text not null
    check (posting_status in ('posted','blocked_missing_quote')),
  block_reason text,
  completed_at timestamptz not null,
  posted_at timestamptz,
  created_at timestamptz not null default now(),
  check (
    posting_status <> 'posted'
    or (
      gross_delivery_fee_piasters is not null
      and maaref_share_piasters is not null
      and courier_earning_piasters is not null
      and completion_bonus_piasters = 400
      and gross_delivery_fee_piasters =
        maaref_share_piasters + courier_earning_piasters
      and posted_at is not null
    )
  )
);

create table if not exists public.platform_courier_expected_remittance_snapshots (
  id uuid primary key default gen_random_uuid(),
  assignment_id uuid not null unique
    references public.platform_delivery_assignments(id) on delete restrict,
  delivery_request_id uuid not null references public.service_requests(id) on delete restrict,
  food_order_request_id uuid references public.service_requests(id) on delete restrict,
  courier_user_id uuid not null references auth.users(id) on delete restrict,
  payment_method text not null check (payment_method in ('cash_on_delivery','online','unknown')),
  expected_customer_amount_piasters bigint,
  expected_delivery_fee_piasters bigint,
  expected_destination_delta_piasters bigint not null default 0 check (expected_destination_delta_piasters >= 0),
  expected_product_unit_fee_piasters bigint,
  expected_maaref_share_piasters bigint,
  expected_remittance_piasters bigint,
  collection_status text not null
    check (collection_status in ('awaiting_cash_confirmation','online_not_applicable','missing_payment_snapshot')),
  created_at timestamptz not null default now(),
  check (
    collection_status <> 'awaiting_cash_confirmation'
    or (
      payment_method='cash_on_delivery'
      and expected_customer_amount_piasters is not null
      and expected_delivery_fee_piasters is not null
      and expected_product_unit_fee_piasters is not null
      and expected_maaref_share_piasters is not null
      and expected_remittance_piasters =
        expected_maaref_share_piasters + expected_product_unit_fee_piasters
    )
  ),
  check (
    collection_status <> 'online_not_applicable'
    or (payment_method='online' and expected_remittance_piasters=0)
  )
);

create or replace function private.prevent_platform_courier_expected_remittance_mutation()
returns trigger
language plpgsql
set search_path=''
as $function$
begin
  raise exception 'Expected remittance snapshots are immutable; reconcile with separate confirmation events';
end
$function$;

revoke all on function private.prevent_platform_courier_expected_remittance_mutation() from public,anon,authenticated;
drop trigger if exists trg_prevent_platform_courier_expected_remittance_mutation
  on public.platform_courier_expected_remittance_snapshots;
create trigger trg_prevent_platform_courier_expected_remittance_mutation
before update or delete on public.platform_courier_expected_remittance_snapshots
for each row execute function private.prevent_platform_courier_expected_remittance_mutation();

alter table public.platform_courier_expected_remittance_snapshots enable row level security;
revoke all on public.platform_courier_expected_remittance_snapshots from public,anon,authenticated;
create index if not exists platform_courier_expected_remittance_courier_idx
  on public.platform_courier_expected_remittance_snapshots(courier_user_id,created_at desc);

create index if not exists platform_courier_delivery_financial_postings_courier_idx
  on public.platform_courier_delivery_financial_postings(courier_user_id,completed_at desc);

alter table public.platform_courier_delivery_financial_postings enable row level security;
revoke all on public.platform_courier_delivery_financial_postings from public,anon,authenticated;

create or replace function private.post_platform_courier_delivery_entitlement()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_gross_piasters bigint;
  v_maaref_piasters bigint;
  v_courier_piasters bigint;
  v_posting_id uuid;
  v_completed_at timestamptz;
  v_food_order_request_id uuid;
  v_payment public.restaurant_order_payment_snapshots%rowtype;
  v_expected_maaref_share_piasters bigint;
  v_collection_status text;
  v_destination_delta_piasters bigint := 0;
  v_adjusted_delivery_fee_piasters bigint := 0;
begin
  if old.status is not distinct from new.status or new.status <> 'delivered' then
    return new;
  end if;

  v_completed_at := coalesce(new.delivered_at,now());

  -- A missing/expired-at-assignment quote is recorded as a blocked financial case.
  -- Delivery proof itself remains valid; finance can resolve the missing source without
  -- inventing an earning amount.
  if new.quoted_delivery_fee_egp is null
     or new.delivery_route_quote_id is null
     or new.route_quote_valid_at_assignment is distinct from true then
    insert into public.platform_courier_delivery_financial_postings(
      assignment_id,delivery_request_id,courier_user_id,posting_status,
      block_reason,completed_at
    ) values (
      new.id,new.delivery_request_id,new.courier_user_id,'blocked_missing_quote',
      'Missing or invalid immutable route quote at assignment time',v_completed_at
    )
    on conflict(assignment_id) do nothing;
    return new;
  end if;

  -- Add only customer-approved positive destination deltas to courier delivery
  -- entitlement. The original route quote and payment snapshot remain immutable.
  select r.parent_request_id into v_food_order_request_id
  from public.service_requests r
  where r.id=new.delivery_request_id and r.request_type='delivery';
  if v_food_order_request_id is not null then
    select coalesce(sum(e.incremental_fee_piasters),0)::bigint
      into v_destination_delta_piasters
    from public.restaurant_order_destination_change_events e
    where e.request_id=v_food_order_request_id;
  end if;

  v_gross_piasters := round(new.quoted_delivery_fee_egp * 100)::bigint
    + v_destination_delta_piasters;
  if v_gross_piasters < 0 then
    raise exception 'Invalid negative delivery quote';
  end if;

  -- Round Maaref share once; courier receives the exact remainder to avoid
  -- losing or creating a piastre. Completion bonus is a separate Maaref-funded credit.
  v_maaref_piasters := round(v_gross_piasters * 0.15)::bigint;
  v_courier_piasters := v_gross_piasters - v_maaref_piasters;

  insert into public.platform_courier_delivery_financial_postings(
    assignment_id,delivery_request_id,courier_user_id,
    gross_delivery_fee_piasters,maaref_share_piasters,
    courier_earning_piasters,completion_bonus_piasters,
    posting_status,completed_at,posted_at
  ) values (
    new.id,new.delivery_request_id,new.courier_user_id,
    v_gross_piasters,v_maaref_piasters,v_courier_piasters,400,
    'posted',v_completed_at,now()
  )
  on conflict(assignment_id) do nothing
  returning id into v_posting_id;

  -- Existing assignment may be retried or its delivered transition replayed.
  -- Only the transaction that created the posting may create its wallet credits.
  if v_posting_id is null then
    return new;
  end if;

  insert into public.platform_courier_wallet_ledger(
    courier_user_id,delivery_request_id,entry_type,amount_egp,status,
    description,source_assignment_id,idempotency_key
  ) values
  (
    new.courier_user_id,new.delivery_request_id,'earning',
    v_courier_piasters::numeric/100,'approved',
    'استحقاق التوصيل بعد خصم حصة معارف 15%',new.id,
    'platform-delivery:'||new.id::text||':courier-earning'
  ),
  (
    new.courier_user_id,new.delivery_request_id,'bonus',
    4.00,'approved',
    'حافز إتمام طلب توصيل',new.id,
    'platform-delivery:'||new.id::text||':completion-bonus'
  )
  on conflict(idempotency_key) where idempotency_key is not null do nothing;

  -- Accrue the expected remittance at the same delivered transition.
  -- This is a provisional collection obligation, not proof that cash was received.
  if v_food_order_request_id is not null then
    select * into v_payment
    from public.restaurant_order_payment_snapshots p
    where p.request_id=v_food_order_request_id;

    if not found then
      insert into public.platform_courier_expected_remittance_snapshots(
        assignment_id,delivery_request_id,food_order_request_id,courier_user_id,
        payment_method,collection_status
      ) values (
        new.id,new.delivery_request_id,v_food_order_request_id,new.courier_user_id,
        'unknown','missing_payment_snapshot'
      )
      on conflict(assignment_id) do nothing;
    else
      v_adjusted_delivery_fee_piasters :=
        v_payment.delivery_fee_piasters + v_destination_delta_piasters;
      if v_payment.payment_method='cash_on_delivery' then
        v_expected_maaref_share_piasters :=
          round(v_adjusted_delivery_fee_piasters*0.15)::bigint;
        v_collection_status := 'awaiting_cash_confirmation';
      else
        v_expected_maaref_share_piasters := 0;
        v_collection_status := 'online_not_applicable';
      end if;

      insert into public.platform_courier_expected_remittance_snapshots(
        assignment_id,delivery_request_id,food_order_request_id,courier_user_id,
        payment_method,expected_customer_amount_piasters,expected_delivery_fee_piasters,
        expected_destination_delta_piasters,expected_product_unit_fee_piasters,
        expected_maaref_share_piasters,expected_remittance_piasters,collection_status
      ) values (
        new.id,new.delivery_request_id,v_food_order_request_id,new.courier_user_id,
        v_payment.payment_method,
        v_payment.expected_customer_amount_piasters+v_destination_delta_piasters,
        v_adjusted_delivery_fee_piasters,v_destination_delta_piasters,
        v_payment.product_unit_fee_piasters,v_expected_maaref_share_piasters,
        case when v_payment.payment_method='cash_on_delivery'
          then v_expected_maaref_share_piasters+v_payment.product_unit_fee_piasters else 0 end,
        v_collection_status
      )
      on conflict(assignment_id) do nothing;
    end if;
  end if;

  return new;
end
$function$;

revoke all on function private.post_platform_courier_delivery_entitlement() from public,anon,authenticated;

drop trigger if exists trg_post_platform_courier_delivery_entitlement
  on public.platform_delivery_assignments;
create trigger trg_post_platform_courier_delivery_entitlement
after update of status on public.platform_delivery_assignments
for each row
when (old.status is distinct from new.status and new.status='delivered')
execute function private.post_platform_courier_delivery_entitlement();

comment on table public.platform_courier_delivery_financial_postings is
  'Idempotent completion posting record for Maaref platform-courier entitlement. Does not represent courier cash collected or remitted.';

create or replace function public.get_my_platform_courier_expected_remittance_summary()
returns jsonb
language plpgsql
stable
security definer
set search_path=''
as $function$
declare
  v_user uuid := (select auth.uid());
  v_expected_piasters bigint := 0;
  v_orders bigint := 0;
  v_missing bigint := 0;
begin
  if v_user is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;

  select coalesce(sum(expected_remittance_piasters),0),count(*)
    into v_expected_piasters,v_orders
  from public.platform_courier_expected_remittance_snapshots
  where courier_user_id=v_user
    and collection_status='awaiting_cash_confirmation';

  select count(*) into v_missing
  from public.platform_courier_expected_remittance_snapshots
  where courier_user_id=v_user
    and collection_status='missing_payment_snapshot';

  return jsonb_build_object(
    'expected_remittance_egp',v_expected_piasters::numeric/100,
    'orders_awaiting_cash_confirmation',v_orders,
    'orders_missing_payment_snapshot',v_missing
  );
end
$function$;

revoke all on function public.get_my_platform_courier_expected_remittance_summary() from public,anon;
grant execute on function public.get_my_platform_courier_expected_remittance_summary() to authenticated;

commit;
