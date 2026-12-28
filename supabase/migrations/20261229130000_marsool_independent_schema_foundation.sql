-- Marsool independent schema foundation.
-- Tables only: no client policies, grants, RPCs, triggers, or production activation.
-- All authorization and state changes remain closed until later reviewed migrations.

create table public.marsool_company_contracts (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  contract_number text not null unique,
  contract_status text not null default 'draft'
    check (contract_status in ('draft','submitted','under_review','approved','active','suspended','expired','terminated','rejected')),
  starts_at timestamptz,
  ends_at timestamptz,
  current_terms_version integer not null default 1 check (current_terms_version > 0),
  terms_snapshot jsonb not null default '{}'::jsonb,
  submitted_at timestamptz,
  reviewed_at timestamptz,
  approved_by uuid references auth.users(id) on delete restrict,
  created_by uuid references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (ends_at is null or starts_at is null or ends_at > starts_at)
);
create index marsool_contracts_org_status_idx
  on public.marsool_company_contracts (organization_id, contract_status);

create table public.marsool_company_contract_events (
  id uuid primary key default gen_random_uuid(),
  contract_id uuid not null references public.marsool_company_contracts(id) on delete restrict,
  actor_user_id uuid references auth.users(id) on delete restrict,
  previous_status text,
  resulting_status text not null,
  reason text,
  terms_version integer not null check (terms_version > 0),
  event_details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index marsool_contract_events_contract_time_idx
  on public.marsool_company_contract_events (contract_id, created_at desc);

create table public.marsool_courier_profiles (
  user_id uuid primary key references auth.users(id) on delete restrict,
  courier_kind text not null check (courier_kind in ('freelance','company')),
  approval_status text not null default 'pending'
    check (approval_status in ('pending','approved','rejected','suspended','revoked')),
  account_status text not null default 'active'
    check (account_status in ('active','suspended','closed')),
  vehicle_details jsonb not null default '{}'::jsonb,
  operational_details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.marsool_company_courier_memberships (
  id uuid primary key default gen_random_uuid(),
  contract_id uuid not null references public.marsool_company_contracts(id) on delete restrict,
  courier_user_id uuid not null references public.marsool_courier_profiles(user_id) on delete restrict,
  membership_status text not null default 'invited'
    check (membership_status in ('invited','pending','active','suspended','revoked')),
  granted_by uuid references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (contract_id, courier_user_id)
);
create index marsool_company_membership_courier_idx
  on public.marsool_company_courier_memberships (courier_user_id, membership_status);

create table public.marsool_courier_groups (
  id uuid primary key default gen_random_uuid(),
  group_name text not null,
  courier_kind text not null check (courier_kind in ('freelance','company')),
  contract_id uuid references public.marsool_company_contracts(id) on delete restrict,
  supervisor_user_id uuid references auth.users(id) on delete restrict,
  shift_start_local time,
  timezone_name text not null default 'Africa/Cairo',
  is_active boolean not null default true,
  created_by uuid references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((courier_kind = 'company' and contract_id is not null) or
         (courier_kind = 'freelance' and contract_id is null))
);
create index marsool_groups_contract_active_idx
  on public.marsool_courier_groups (contract_id, is_active);

create table public.marsool_group_members (
  group_id uuid not null references public.marsool_courier_groups(id) on delete restrict,
  courier_user_id uuid not null references public.marsool_courier_profiles(user_id) on delete restrict,
  is_active boolean not null default true,
  joined_at timestamptz not null default now(),
  left_at timestamptz,
  primary key (group_id, courier_user_id),
  check (left_at is null or left_at >= joined_at)
);
create index marsool_group_members_courier_idx
  on public.marsool_group_members (courier_user_id, is_active);

create table public.marsool_group_zones (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references public.marsool_courier_groups(id) on delete restrict,
  zone_name text not null,
  city_code text,
  zone_definition jsonb not null,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
create index marsool_group_zones_group_active_idx
  on public.marsool_group_zones (group_id, is_active);

create table public.marsool_group_shifts (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references public.marsool_courier_groups(id) on delete restrict,
  shift_name text not null,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  configured_start_local time not null,
  configured_timezone text not null,
  supervisor_user_id uuid references auth.users(id) on delete restrict,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  check (ends_at > starts_at)
);
create index marsool_group_shifts_group_time_idx
  on public.marsool_group_shifts (group_id, starts_at desc);

create table public.marsool_pricing_policies (
  id uuid primary key default gen_random_uuid(),
  policy_name text not null,
  journey_scope text not null check (journey_scope in ('within_city','between_cities')),
  city_code text,
  base_fare numeric(12,2) not null check (base_fare >= 0),
  per_km_rate numeric(12,2) not null check (per_km_rate >= 0),
  minimum_fare numeric(12,2) not null check (minimum_fare >= 0),
  currency_code text not null default 'EGP',
  effective_from timestamptz not null,
  effective_until timestamptz,
  policy_version integer not null check (policy_version > 0),
  is_active boolean not null default false,
  created_by uuid references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  check (effective_until is null or effective_until > effective_from),
  unique (policy_name, policy_version)
);
create index marsool_pricing_active_idx
  on public.marsool_pricing_policies (journey_scope, city_code, effective_from)
  where is_active;

create table public.marsool_delivery_requests (
  id uuid primary key default gen_random_uuid(),
  customer_user_id uuid not null references auth.users(id) on delete restrict,
  request_status text not null default 'draft'
    check (request_status in ('draft','quoted','open','offered','accepted','picked_up','in_transit','delivered','cancelled','expired','disputed','failed')),
  request_kind text not null default 'parcel',
  origin_snapshot jsonb not null,
  destination_snapshot jsonb not null,
  shipment_details jsonb not null default '{}'::jsonb,
  quoted_distance_km numeric(10,3) check (quoted_distance_km is null or quoted_distance_km >= 0),
  quoted_fare numeric(12,2) check (quoted_fare is null or quoted_fare >= 0),
  currency_code text not null default 'EGP',
  pricing_policy_id uuid references public.marsool_pricing_policies(id) on delete restrict,
  pricing_policy_snapshot jsonb,
  idempotency_key text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (customer_user_id, idempotency_key)
);
create index marsool_requests_customer_time_idx
  on public.marsool_delivery_requests (customer_user_id, created_at desc);
create index marsool_requests_status_time_idx
  on public.marsool_delivery_requests (request_status, created_at);

create table public.marsool_dispatch_assignments (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.marsool_delivery_requests(id) on delete restrict,
  courier_user_id uuid not null references public.marsool_courier_profiles(user_id) on delete restrict,
  courier_kind text not null check (courier_kind in ('freelance','company')),
  company_contract_id uuid references public.marsool_company_contracts(id) on delete restrict,
  assignment_status text not null
    check (assignment_status in ('offered','accepted','declined','expired','cancelled','completed')),
  offered_at timestamptz not null default now(),
  expires_at timestamptz not null,
  responded_at timestamptz,
  idempotency_key text not null,
  created_at timestamptz not null default now(),
  check ((courier_kind = 'company' and company_contract_id is not null) or
         (courier_kind = 'freelance' and company_contract_id is null)),
  check (expires_at > offered_at),
  unique (courier_user_id, idempotency_key)
);
create index marsool_assignments_request_status_idx
  on public.marsool_dispatch_assignments (request_id, assignment_status);
create index marsool_assignments_courier_status_idx
  on public.marsool_dispatch_assignments (courier_user_id, assignment_status);
create unique index marsool_one_accepted_assignment_per_request
  on public.marsool_dispatch_assignments (request_id)
  where assignment_status = 'accepted';

create table public.marsool_dispatch_events (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.marsool_delivery_requests(id) on delete restrict,
  assignment_id uuid references public.marsool_dispatch_assignments(id) on delete restrict,
  actor_user_id uuid references auth.users(id) on delete restrict,
  event_type text not null,
  previous_status text,
  resulting_status text,
  event_details jsonb not null default '{}'::jsonb,
  idempotency_key text not null unique,
  created_at timestamptz not null default now()
);
create index marsool_dispatch_events_request_time_idx
  on public.marsool_dispatch_events (request_id, created_at);

create table public.marsool_presence (
  courier_user_id uuid primary key references public.marsool_courier_profiles(user_id) on delete restrict,
  is_available boolean not null default false,
  last_latitude numeric(10,7),
  last_longitude numeric(10,7),
  last_location_at timestamptz,
  heartbeat_at timestamptz,
  updated_at timestamptz not null default now(),
  check (last_latitude is null or last_latitude between -90 and 90),
  check (last_longitude is null or last_longitude between -180 and 180)
);

create table public.marsool_finance_ledger (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.marsool_delivery_requests(id) on delete restrict,
  assignment_id uuid references public.marsool_dispatch_assignments(id) on delete restrict,
  courier_user_id uuid references public.marsool_courier_profiles(user_id) on delete restrict,
  company_contract_id uuid references public.marsool_company_contracts(id) on delete restrict,
  courier_kind text not null check (courier_kind in ('freelance','company')),
  entry_kind text not null,
  amount numeric(12,2) not null,
  currency_code text not null default 'EGP',
  source_key text not null unique,
  terms_snapshot jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index marsool_finance_request_idx
  on public.marsool_finance_ledger (request_id, created_at);
create index marsool_finance_courier_idx
  on public.marsool_finance_ledger (courier_user_id, created_at);

create table public.marsool_partner_assistance (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.marsool_delivery_requests(id) on delete restrict,
  primary_assignment_id uuid not null references public.marsool_dispatch_assignments(id) on delete restrict,
  primary_courier_user_id uuid not null references public.marsool_courier_profiles(user_id) on delete restrict,
  requested_reason text not null,
  assistance_status text not null default 'requested'
    check (assistance_status in ('requested','offered','accepted','declined','expired','active','ended','cancelled')),
  selected_partner_user_id uuid references public.marsool_courier_profiles(user_id) on delete restrict,
  selected_by_support_user_id uuid references auth.users(id) on delete restrict,
  offered_at timestamptz,
  offer_expires_at timestamptz,
  accepted_at timestamptz,
  addresses_revealed_at timestamptz,
  assistance_started_at timestamptz,
  assistance_ended_at timestamptz,
  agreed_compensation numeric(12,2) check (agreed_compensation is null or agreed_compensation >= 0),
  currency_code text not null default 'EGP',
  compensation_snapshot jsonb,
  idempotency_key text not null unique,
  created_at timestamptz not null default now(),
  check (offer_expires_at is null or offered_at is null or offer_expires_at > offered_at)
);
create unique index marsool_one_active_partner_per_request
  on public.marsool_partner_assistance (request_id)
  where assistance_status in ('offered','accepted','active');

-- Fail closed: no direct client access. Later migrations may add narrowly-scoped
-- policies only where required; all mutations are intended to go through RPCs.
alter table public.marsool_company_contracts enable row level security;
alter table public.marsool_company_contract_events enable row level security;
alter table public.marsool_courier_profiles enable row level security;
alter table public.marsool_company_courier_memberships enable row level security;
alter table public.marsool_courier_groups enable row level security;
alter table public.marsool_group_members enable row level security;
alter table public.marsool_group_zones enable row level security;
alter table public.marsool_group_shifts enable row level security;
alter table public.marsool_pricing_policies enable row level security;
alter table public.marsool_delivery_requests enable row level security;
alter table public.marsool_dispatch_assignments enable row level security;
alter table public.marsool_dispatch_events enable row level security;
alter table public.marsool_presence enable row level security;
alter table public.marsool_finance_ledger enable row level security;
alter table public.marsool_partner_assistance enable row level security;

revoke all on public.marsool_company_contracts from anon, authenticated;
revoke all on public.marsool_company_contract_events from anon, authenticated;
revoke all on public.marsool_courier_profiles from anon, authenticated;
revoke all on public.marsool_company_courier_memberships from anon, authenticated;
revoke all on public.marsool_courier_groups from anon, authenticated;
revoke all on public.marsool_group_members from anon, authenticated;
revoke all on public.marsool_group_zones from anon, authenticated;
revoke all on public.marsool_group_shifts from anon, authenticated;
revoke all on public.marsool_pricing_policies from anon, authenticated;
revoke all on public.marsool_delivery_requests from anon, authenticated;
revoke all on public.marsool_dispatch_assignments from anon, authenticated;
revoke all on public.marsool_dispatch_events from anon, authenticated;
revoke all on public.marsool_presence from anon, authenticated;
revoke all on public.marsool_finance_ledger from anon, authenticated;
revoke all on public.marsool_partner_assistance from anon, authenticated;

comment on table public.marsool_company_contracts is
  'Independent Marsool contracts; a delivery_company organization has no Marsool rights without an active contract.';
comment on table public.marsool_courier_profiles is
  'Independent Marsool courier identity; never aliases the direct-restaurant Maaref courier lane.';
comment on table public.marsool_delivery_requests is
  'Independent Marsool customer requests; deliberately separate from service_requests.';
comment on table public.marsool_finance_ledger is
  'Independent Marsool ledger; never shares direct-restaurant or general delivery wallet ledgers.';
comment on table public.marsool_partner_assistance is
  'Support-controlled assisting courier on the original request; not a second delivery assignment.';
