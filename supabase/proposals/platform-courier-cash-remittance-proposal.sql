-- PROPOSAL ONLY. Do not apply to production or place under supabase/migrations yet.
-- Additive Maaref platform-courier cash collection and remittance model.
-- Depends on the separately reviewed completion-snapshot proposal.
-- This file defines storage constraints only; trusted posting RPCs are a later gated step.

begin;

create table if not exists public.platform_courier_collection_events (
  id uuid primary key default gen_random_uuid(),
  assignment_id uuid not null references public.platform_delivery_assignments(id) on delete restrict,
  delivery_request_id uuid not null references public.service_requests(id) on delete restrict,
  courier_user_id uuid not null references auth.users(id) on delete restrict,
  payment_method text not null check (payment_method in ('cash','online','unknown')),
  expected_customer_amount_piasters bigint not null check (expected_customer_amount_piasters >= 0),
  courier_cash_collected_piasters bigint not null default 0 check (courier_cash_collected_piasters >= 0),
  courier_cash_delivery_component_piasters bigint not null default 0 check (courier_cash_delivery_component_piasters >= 0),
  courier_cash_product_unit_component_piasters bigint not null default 0 check (courier_cash_product_unit_component_piasters >= 0),
  check (courier_cash_delivery_component_piasters + courier_cash_product_unit_component_piasters <= courier_cash_collected_piasters),
  verification_status text not null default 'pending'
    check (verification_status in ('pending','verified','disputed','reversed')),
  source_reference text,
  idempotency_key text not null unique,
  recorded_by uuid references auth.users(id) on delete restrict,
  verified_by uuid references auth.users(id) on delete restrict,
  collected_at timestamptz,
  verified_at timestamptz,
  created_at timestamptz not null default now(),
  check (courier_cash_collected_piasters <= expected_customer_amount_piasters),
  check (payment_method = 'cash' or courier_cash_collected_piasters = 0),
  check ((verification_status <> 'verified') or (verified_by is not null and verified_at is not null))
);

create index if not exists platform_courier_collection_events_courier_idx
  on public.platform_courier_collection_events(courier_user_id,created_at desc);
create index if not exists platform_courier_collection_events_request_idx
  on public.platform_courier_collection_events(delivery_request_id);

create table if not exists public.platform_courier_remittance_obligations (
  id uuid primary key default gen_random_uuid(),
  collection_event_id uuid not null references public.platform_courier_collection_events(id) on delete restrict,
  courier_user_id uuid not null references auth.users(id) on delete restrict,
  obligation_type text not null
    check (obligation_type in ('maaref_delivery_share','restaurant_product_unit_fee','other_approved_collection')),
  amount_piasters bigint not null check (amount_piasters > 0),
  policy_snapshot jsonb not null default '{}'::jsonb,
  idempotency_key text not null unique,
  assessed_at timestamptz not null default now(),
  assessed_by uuid references auth.users(id) on delete restrict,
  unique(collection_event_id,obligation_type)
);

create index if not exists platform_courier_remittance_obligations_courier_idx
  on public.platform_courier_remittance_obligations(courier_user_id,assessed_at desc);

create table if not exists public.platform_courier_remittance_receipts (
  id uuid primary key default gen_random_uuid(),
  courier_user_id uuid not null references auth.users(id) on delete restrict,
  receipt_number text not null unique,
  amount_piasters bigint not null check (amount_piasters > 0),
  payment_channel text not null check (payment_channel in ('cash','bank_transfer','instapay','other')),
  received_by uuid not null references auth.users(id) on delete restrict,
  received_at timestamptz not null default now(),
  idempotency_key text not null unique,
  note text,
  created_at timestamptz not null default now()
);

create index if not exists platform_courier_remittance_receipts_courier_idx
  on public.platform_courier_remittance_receipts(courier_user_id,received_at desc);

create table if not exists public.platform_courier_remittance_allocations (
  id uuid primary key default gen_random_uuid(),
  receipt_id uuid not null references public.platform_courier_remittance_receipts(id) on delete restrict,
  obligation_id uuid not null references public.platform_courier_remittance_obligations(id) on delete restrict,
  courier_user_id uuid not null references auth.users(id) on delete restrict,
  amount_piasters bigint not null check (amount_piasters > 0),
  idempotency_key text not null unique,
  created_at timestamptz not null default now(),
  unique(receipt_id,obligation_id)
);

create index if not exists platform_courier_remittance_allocations_obligation_idx
  on public.platform_courier_remittance_allocations(obligation_id);

create table if not exists public.platform_courier_remittance_reversals (
  id uuid primary key default gen_random_uuid(),
  receipt_id uuid references public.platform_courier_remittance_receipts(id) on delete restrict,
  obligation_id uuid references public.platform_courier_remittance_obligations(id) on delete restrict,
  amount_piasters bigint not null check (amount_piasters > 0),
  reason text not null check (length(trim(reason)) >= 5),
  reversed_by uuid not null references auth.users(id) on delete restrict,
  idempotency_key text not null unique,
  created_at timestamptz not null default now(),
  check (num_nonnulls(receipt_id,obligation_id) = 1)
);

create index if not exists platform_courier_remittance_reversals_receipt_idx
  on public.platform_courier_remittance_reversals(receipt_id);
create index if not exists platform_courier_remittance_reversals_obligation_idx
  on public.platform_courier_remittance_reversals(obligation_id);

-- Collection evidence may move once from pending to verified/disputed.
-- All other finance rows are append-only; corrections use reversal rows.
create or replace function private.guard_platform_courier_remittance_history()
returns trigger
language plpgsql
set search_path=''
as $function$
begin
  if tg_op='DELETE' then
    raise exception 'Financial history is append-only; use a linked reversal';
  end if;

  if tg_table_name='platform_courier_collection_events'
     and old.verification_status='pending'
     and new.verification_status in ('verified','disputed')
     and old.id=new.id
     and old.assignment_id=new.assignment_id
     and old.delivery_request_id=new.delivery_request_id
     and old.courier_user_id=new.courier_user_id
     and old.payment_method=new.payment_method
     and old.expected_customer_amount_piasters=new.expected_customer_amount_piasters
     and old.courier_cash_collected_piasters=new.courier_cash_collected_piasters
     and old.courier_cash_delivery_component_piasters=new.courier_cash_delivery_component_piasters
     and old.courier_cash_product_unit_component_piasters=new.courier_cash_product_unit_component_piasters
     and old.source_reference is not distinct from new.source_reference
     and old.recorded_by is not distinct from new.recorded_by
     and old.collected_at is not distinct from new.collected_at
     and old.idempotency_key=new.idempotency_key
     and old.created_at=new.created_at
     then return new;
  end if;

  raise exception 'Financial history is immutable; append a compensating event';
end
$function$;

revoke all on function private.guard_platform_courier_remittance_history() from public,anon,authenticated;

create trigger trg_guard_platform_courier_collection_history
before update or delete on public.platform_courier_collection_events
for each row execute function private.guard_platform_courier_remittance_history();

create trigger trg_guard_platform_courier_obligation_history
before update or delete on public.platform_courier_remittance_obligations
for each row execute function private.guard_platform_courier_remittance_history();

create trigger trg_guard_platform_courier_receipt_history
before update or delete on public.platform_courier_remittance_receipts
for each row execute function private.guard_platform_courier_remittance_history();

create trigger trg_guard_platform_courier_allocation_history
before update or delete on public.platform_courier_remittance_allocations
for each row execute function private.guard_platform_courier_remittance_history();

create trigger trg_guard_platform_courier_reversal_history
before update or delete on public.platform_courier_remittance_reversals
for each row execute function private.guard_platform_courier_remittance_history();

-- All financial records are server-written through finance-controlled RPCs only.
-- No direct client table access is granted by this proposal.
alter table public.platform_courier_collection_events enable row level security;
alter table public.platform_courier_remittance_obligations enable row level security;
alter table public.platform_courier_remittance_receipts enable row level security;
alter table public.platform_courier_remittance_allocations enable row level security;
alter table public.platform_courier_remittance_reversals enable row level security;

revoke all on public.platform_courier_collection_events from public,anon,authenticated;
revoke all on public.platform_courier_remittance_obligations from public,anon,authenticated;
revoke all on public.platform_courier_remittance_receipts from public,anon,authenticated;
revoke all on public.platform_courier_remittance_allocations from public,anon,authenticated;
revoke all on public.platform_courier_remittance_reversals from public,anon,authenticated;

comment on table public.platform_courier_collection_events is
  'Server-recorded payment/collection evidence. Only verified courier cash creates courier remittance obligations.';
comment on table public.platform_courier_remittance_obligations is
  'Immutable amounts owed by a Maaref platform courier from verified collections; not courier earnings.';
comment on table public.platform_courier_remittance_receipts is
  'Append-only receipt header for full or partial courier remittances to Maaref.';
comment on table public.platform_courier_remittance_allocations is
  'Immutable allocations of remittance receipts to assessed obligations.';
comment on table public.platform_courier_remittance_reversals is
  'Append-only compensating events for receipt or obligation corrections; never edits the original event.';

commit;
