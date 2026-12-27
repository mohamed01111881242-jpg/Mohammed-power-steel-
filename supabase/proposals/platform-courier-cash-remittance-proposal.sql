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
  status text not null default 'posted' check (status in ('posted','reversed','disputed')),
  reversal_of_receipt_id uuid unique references public.platform_courier_remittance_receipts(id) on delete restrict,
  note text,
  created_at timestamptz not null default now(),
  check (reversal_of_receipt_id is null or status = 'posted')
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

-- All financial records are server-written through finance-controlled RPCs only.
-- No direct client table access is granted by this proposal.
alter table public.platform_courier_collection_events enable row level security;
alter table public.platform_courier_remittance_obligations enable row level security;
alter table public.platform_courier_remittance_receipts enable row level security;
alter table public.platform_courier_remittance_allocations enable row level security;

revoke all on public.platform_courier_collection_events from public,anon,authenticated;
revoke all on public.platform_courier_remittance_obligations from public,anon,authenticated;
revoke all on public.platform_courier_remittance_receipts from public,anon,authenticated;
revoke all on public.platform_courier_remittance_allocations from public,anon,authenticated;

comment on table public.platform_courier_collection_events is
  'Server-recorded payment/collection evidence. Only verified courier cash creates courier remittance obligations.';
comment on table public.platform_courier_remittance_obligations is
  'Immutable amounts owed by a Maaref platform courier from verified collections; not courier earnings.';
comment on table public.platform_courier_remittance_receipts is
  'Append-only receipt header for full or partial courier remittances to Maaref.';
comment on table public.platform_courier_remittance_allocations is
  'Immutable allocations of remittance receipts to assessed obligations.';

commit;
