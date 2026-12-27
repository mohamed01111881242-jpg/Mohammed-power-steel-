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

  v_gross_piasters := round(new.quoted_delivery_fee_egp * 100)::bigint;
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

commit;
