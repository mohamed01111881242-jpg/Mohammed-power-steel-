-- PROPOSED ONLY — NOT A SUPABASE MIGRATION AND NOT APPLIED.
-- Sports facility booking pilot schema draft.
-- Target: commercial sports pilot; no real tenant or user is provisioned here.
--
-- This is an implementation draft for review, not a command to execute.
-- Preconditions before promotion into supabase/migrations:
--   1) Re-fetch and diff all referenced live constraints/columns.
--   2) Review each new table's grants, RLS, RPC access model and Data API exposure.
--   3) Add separately reviewed trusted provisioning/invitation/booking RPCs.
--   4) Run in isolated staging with synthetic identities and concurrency tests.
--   5) Obtain explicit approval for applying any migration.
--
-- Deliberately omitted: CREATE EXTENSION, public/anon grants, SECURITY DEFINER
-- functions, RLS policies, tenant creation, license issuance, seed rows,
-- real customer data, payment gateway, public booking and push notifications.

begin;

-- Composite parent key enables tenant-safe references without inventing
-- a second branch identifier. Since id is already a PK this is logically
-- redundant but required as a referenced composite key.
alter table commercial.tenant_branches
  add constraint tenant_branches_tenant_id_id_uq unique (tenant_id, id);

create table commercial.sports_branch_profiles (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  tenant_branch_id uuid not null,
  sports_activity_code text not null default 'football_facility'
    check (sports_activity_code ~ '^[a-z][a-z0-9_]{1,63}$'),
  profile_status text not null default 'draft'
    check (profile_status in ('draft','active','suspended','archived')),
  timezone text not null default 'Africa/Cairo',
  currency_code text not null default 'EGP'
    check (currency_code ~ '^[A-Z]{3}$'),
  created_by uuid references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint sports_branch_profiles_tenant_branch_uq unique (tenant_id, tenant_branch_id),
  constraint sports_branch_profiles_scope_id_uq unique (tenant_id, tenant_branch_id, id),
  constraint sports_branch_profiles_branch_fk
    foreign key (tenant_id, tenant_branch_id)
    references commercial.tenant_branches(tenant_id, id) on delete restrict
);

-- A facility is a physical site within the canonical commercial branch.
create table commercial.sports_facilities (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  tenant_branch_id uuid not null,
  sports_branch_profile_id uuid not null,
  facility_code text not null check (facility_code ~ '^[a-z0-9][a-z0-9_-]{1,47}$'),
  display_name text not null check (char_length(btrim(display_name)) between 2 and 120),
  facility_type text not null default 'sports_venue'
    check (facility_type in ('sports_venue','sports_complex','indoor_center','outdoor_center')),
  address_text text,
  map_place_reference text,
  -- Canonical navigation point belongs to the physical facility, not the branch
  -- or each individual pitch/resource. Coordinates are WGS84 decimal degrees.
  latitude numeric(9,6),
  longitude numeric(9,6),
  location_status text not null default 'missing'
    check (location_status in ('missing','pending_verification','verified','needs_correction')),
  location_source text
    check (location_source in ('map_pin','device_gps','admin_correction')),
  location_accuracy_m numeric(8,2)
    check (location_accuracy_m is null or location_accuracy_m >= 0),
  location_verified_by uuid references auth.users(id) on delete restrict,
  location_verified_at timestamptz,
  location_version integer not null default 1 check (location_version >= 1),
  facility_status text not null default 'draft'
    check (facility_status in ('draft','active','inactive','maintenance','archived')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint sports_facilities_code_uq unique (tenant_id, tenant_branch_id, facility_code),
  constraint sports_facilities_scope_id_uq unique (tenant_id, tenant_branch_id, id),
  constraint sports_facilities_coordinate_pair_check
    check ((latitude is null and longitude is null)
        or (latitude is not null and longitude is not null)),
  constraint sports_facilities_latitude_range_check
    check (latitude is null or latitude between -90 and 90),
  constraint sports_facilities_longitude_range_check
    check (longitude is null or longitude between -180 and 180),
  constraint sports_facilities_location_state_check
    check (
      (location_status = 'missing' and latitude is null and longitude is null)
      or
      (location_status in ('pending_verification','needs_correction')
        and latitude is not null and longitude is not null)
      or
      (location_status = 'verified' and latitude is not null and longitude is not null
        and location_verified_by is not null and location_verified_at is not null)
    ),
  constraint sports_facilities_profile_fk
    foreign key (tenant_id, tenant_branch_id, sports_branch_profile_id)
    references commercial.sports_branch_profiles(tenant_id, tenant_branch_id, id) on delete restrict
);

-- A navigation-ready facility requires a verified coordinate pair. Verification
-- identity/time and location_version must be changed only by reviewed trusted RPCs.
-- A pin edit must append an audit event containing old/new coordinates, actor,
-- source and reason before the new point is exposed to player navigation.
-- The bookable resource is the pitch/court, not the facility itself.
create table commercial.sports_booking_resources (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  tenant_branch_id uuid not null,
  facility_id uuid not null,
  resource_code text not null check (resource_code ~ '^[a-z0-9][a-z0-9_-]{1,47}$'),
  display_name text not null check (char_length(btrim(display_name)) between 2 and 120),
  sport_code text not null default 'football',
  resource_type text not null
    check (resource_type in ('football_5_a_side','football_7_a_side','football_11_a_side','court','other')),
  capacity integer check (capacity is null or capacity between 1 and 500),
  duration_minutes_min integer not null default 60 check (duration_minutes_min between 15 and 1440),
  duration_minutes_step integer not null default 30 check (duration_minutes_step between 5 and 240),
  resource_status text not null default 'draft'
    check (resource_status in ('draft','active','inactive','maintenance','archived')),
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint sports_booking_resources_code_uq unique (tenant_id, tenant_branch_id, resource_code),
  constraint sports_booking_resources_scope_id_uq unique (tenant_id, tenant_branch_id, id),
  constraint sports_booking_resources_facility_fk
    foreign key (tenant_id, tenant_branch_id, facility_id)
    references commercial.sports_facilities(tenant_id, tenant_branch_id, id) on delete restrict
);

-- Branch staff scope is an extension of BOTH existing membership layers:
-- tenant membership is checked by trusted RPC; organization_membership_id
-- points to membership on the exact branch organization. role_code allows
-- a pilot accountant without changing public.memberships.member_role.
create table commercial.sports_branch_staff (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  tenant_branch_id uuid not null,
  user_id uuid not null references auth.users(id) on delete restrict,
  organization_membership_id uuid not null references public.memberships(id) on delete restrict,
  role_code text not null
    check (role_code in ('branch_manager','reception','accountant_readonly')),
  staff_status text not null default 'invited'
    check (staff_status in ('invited','active','suspended','revoked')),
  permission_overrides jsonb not null default '{}'::jsonb
    check (jsonb_typeof(permission_overrides) = 'object'),
  invited_by uuid references auth.users(id) on delete restrict,
  activated_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint sports_branch_staff_scope_user_uq unique (tenant_id, tenant_branch_id, user_id),
  constraint sports_branch_staff_scope_id_uq unique (tenant_id, tenant_branch_id, id),
  constraint sports_branch_staff_branch_fk
    foreign key (tenant_id, tenant_branch_id)
    references commercial.tenant_branches(tenant_id, id) on delete restrict,
  constraint sports_branch_staff_active_check
    check (staff_status <> 'active' or activated_at is not null)
);

-- Weekly opening windows use local wall-clock time in the profile timezone.
-- Overnight windows are deliberately rejected in phase one; represent them
-- as two explicit windows spanning adjacent weekdays.
create table commercial.sports_resource_weekly_hours (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  tenant_branch_id uuid not null,
  resource_id uuid not null,
  weekday smallint not null check (weekday between 1 and 7),
  opens_at time not null,
  closes_at time not null,
  valid_from date,
  valid_to date,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  constraint sports_resource_weekly_hours_time_check check (closes_at > opens_at),
  constraint sports_resource_weekly_hours_dates_check
    check (valid_to is null or valid_from is null or valid_to >= valid_from),
  constraint sports_resource_weekly_hours_resource_fk
    foreign key (tenant_id, tenant_branch_id, resource_id)
    references commercial.sports_booking_resources(tenant_id, tenant_branch_id, id) on delete restrict
);

-- One-off closures and maintenance blocks. All instants are timestamptz.
create table commercial.sports_resource_time_blocks (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  tenant_branch_id uuid not null,
  resource_id uuid not null,
  block_type text not null check (block_type in ('closure','maintenance','owner_block')),
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  reason text,
  created_by uuid references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  constraint sports_resource_time_blocks_range_check check (ends_at > starts_at),
  constraint sports_resource_time_blocks_resource_fk
    foreign key (tenant_id, tenant_branch_id, resource_id)
    references commercial.sports_booking_resources(tenant_id, tenant_branch_id, id) on delete restrict
);

-- Price rules are evaluated on the server. A deterministic priority and
-- explicit local-time/date conditions are stored; conflicting active rules
-- must be rejected by the future configuration RPC.
create table commercial.sports_resource_price_rules (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  tenant_branch_id uuid not null,
  resource_id uuid not null,
  rule_code text not null check (rule_code ~ '^[a-z0-9][a-z0-9_-]{1,47}$'),
  price_kind text not null check (price_kind in ('standard','peak','date_override')),
  amount numeric(12,2) not null check (amount >= 0),
  currency_code text not null check (currency_code ~ '^[A-Z]{3}$'),
  weekdays smallint[] not null default array[1,2,3,4,5,6,7]::smallint[],
  local_start_time time,
  local_end_time time,
  valid_from date,
  valid_to date,
  priority integer not null default 100,
  is_active boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint sports_resource_price_rules_code_uq unique (tenant_id, tenant_branch_id, resource_id, rule_code),
  constraint sports_resource_price_rules_scope_id_uq unique (tenant_id, tenant_branch_id, id),
  constraint sports_resource_price_rules_weekdays_check
    check (cardinality(weekdays) between 1 and 7 and weekdays <@ array[1,2,3,4,5,6,7]::smallint[]),
  constraint sports_resource_price_rules_local_window_check
    check ((local_start_time is null and local_end_time is null)
       or (local_start_time is not null and local_end_time is not null and local_end_time > local_start_time)),
  constraint sports_resource_price_rules_dates_check
    check (valid_to is null or valid_from is null or valid_to >= valid_from),
  constraint sports_resource_price_rules_resource_fk
    foreign key (tenant_id, tenant_branch_id, resource_id)
    references commercial.sports_booking_resources(tenant_id, tenant_branch_id, id) on delete restrict
);

-- Booking state and manual payment ledger are separate by design.
-- Pending and confirmed are the only blocking states in this first pilot.
create table commercial.sports_bookings (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  tenant_branch_id uuid not null,
  resource_id uuid not null,
  customer_user_id uuid not null references auth.users(id) on delete restrict,
  created_by uuid not null references auth.users(id) on delete restrict,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  booking_status text not null default 'pending'
    check (booking_status in ('pending','confirmed','rejected','cancelled','expired','completed','no_show')),
  price_amount numeric(12,2) not null check (price_amount >= 0),
  currency_code text not null check (currency_code ~ '^[A-Z]{3}$'),
  price_rule_id uuid references commercial.sports_resource_price_rules(id) on delete restrict,
  price_rule_snapshot jsonb not null default '{}'::jsonb
    check (jsonb_typeof(price_rule_snapshot) = 'object'),
  idempotency_key text not null check (char_length(idempotency_key) between 12 and 160),
  request_fingerprint text not null check (char_length(request_fingerprint) between 32 and 128),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint sports_bookings_range_check check (ends_at > starts_at),
  constraint sports_bookings_idempotency_uq unique (tenant_id, created_by, idempotency_key),
  constraint sports_bookings_scope_id_uq unique (tenant_id, tenant_branch_id, id),
  constraint sports_bookings_resource_fk
    foreign key (tenant_id, tenant_branch_id, resource_id)
    references commercial.sports_booking_resources(tenant_id, tenant_branch_id, id) on delete restrict,
  constraint sports_bookings_price_rule_scope_fk
    foreign key (tenant_id, tenant_branch_id, price_rule_id)
    references commercial.sports_resource_price_rules(tenant_id, tenant_branch_id, id) on delete restrict
);

create table commercial.sports_booking_status_events (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  tenant_branch_id uuid not null,
  booking_id uuid not null,
  from_status text,
  to_status text not null
    check (to_status in ('pending','confirmed','rejected','cancelled','expired','completed','no_show')),
  actor_user_id uuid not null references auth.users(id) on delete restrict,
  reason text,
  event_metadata jsonb not null default '{}'::jsonb
    check (jsonb_typeof(event_metadata) = 'object'),
  created_at timestamptz not null default now(),
  constraint sports_booking_status_events_booking_fk
    foreign key (tenant_id, tenant_branch_id, booking_id)
    references commercial.sports_bookings(tenant_id, tenant_branch_id, id) on delete restrict
);

-- Test bookkeeping only. This is NOT proof of settlement and has no processor
-- credentials, card/bank details, automatic refunds or external payment calls.
create table commercial.sports_manual_payment_entries (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  tenant_branch_id uuid not null,
  booking_id uuid not null,
  amount numeric(12,2) not null check (amount >= 0),
  currency_code text not null check (currency_code ~ '^[A-Z]{3}$'),
  entry_state text not null check (entry_state in ('recorded','voided','refunded_manually')),
  method_label text not null check (char_length(btrim(method_label)) between 2 and 40),
  reference_note text,
  idempotency_key text not null check (char_length(idempotency_key) between 12 and 160),
  recorded_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  constraint sports_manual_payment_entries_idempotency_uq
    unique (tenant_id, booking_id, idempotency_key),
  constraint sports_manual_payment_entries_booking_fk
    foreign key (tenant_id, tenant_branch_id, booking_id)
    references commercial.sports_bookings(tenant_id, tenant_branch_id, id) on delete restrict
);

-- Append-only audit intent. Actual immutability must be enforced by grants/RPC
-- and tested; a table definition alone does not make rows append-only.
create table commercial.sports_booking_audit_events (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  tenant_branch_id uuid not null,
  actor_user_id uuid references auth.users(id) on delete restrict,
  action_code text not null check (action_code ~ '^[a-z][a-z0-9_.-]{1,95}$'),
  entity_type text not null check (entity_type in ('branch','facility','resource','hours','time_block','price_rule','booking','payment_entry','staff')),
  entity_id uuid not null,
  safe_metadata jsonb not null default '{}'::jsonb
    check (jsonb_typeof(safe_metadata) = 'object'),
  created_at timestamptz not null default now(),
  constraint sports_booking_audit_events_branch_fk
    foreign key (tenant_id, tenant_branch_id)
    references commercial.tenant_branches(tenant_id, id) on delete restrict
);

-- Query indexes for schedules, closures, bookings and branch staff.
create index sports_branch_staff_user_status_idx
  on commercial.sports_branch_staff(user_id, staff_status, tenant_id, tenant_branch_id);
create index sports_resource_weekly_hours_lookup_idx
  on commercial.sports_resource_weekly_hours(tenant_id, tenant_branch_id, resource_id, weekday)
  where is_active;
create index sports_resource_time_blocks_window_idx
  on commercial.sports_resource_time_blocks(tenant_id, tenant_branch_id, resource_id, starts_at, ends_at);
create index sports_resource_price_rules_active_idx
  on commercial.sports_resource_price_rules(tenant_id, tenant_branch_id, resource_id, priority)
  where is_active;
create index sports_bookings_resource_window_idx
  on commercial.sports_bookings(tenant_id, tenant_branch_id, resource_id, starts_at, ends_at)
  where booking_status in ('pending','confirmed');
create index sports_bookings_customer_history_idx
  on commercial.sports_bookings(customer_user_id, created_at desc);
create index sports_booking_status_events_history_idx
  on commercial.sports_booking_status_events(tenant_id, tenant_branch_id, booking_id, created_at);
create index sports_manual_payment_entries_booking_idx
  on commercial.sports_manual_payment_entries(tenant_id, tenant_branch_id, booking_id, created_at);
create index sports_booking_audit_events_branch_time_idx
  on commercial.sports_booking_audit_events(tenant_id, tenant_branch_id, created_at desc);

-- RLS is enabled as a defense-in-depth baseline. No client grants or policies
-- are included here; the pilot must use reviewed RPC-only access until a
-- complete policy matrix is approved. RLS without grants/RPC is not an API.
alter table commercial.sports_branch_profiles enable row level security;
alter table commercial.sports_facilities enable row level security;
alter table commercial.sports_booking_resources enable row level security;
alter table commercial.sports_branch_staff enable row level security;
alter table commercial.sports_resource_weekly_hours enable row level security;
alter table commercial.sports_resource_time_blocks enable row level security;
alter table commercial.sports_resource_price_rules enable row level security;
alter table commercial.sports_bookings enable row level security;
alter table commercial.sports_booking_status_events enable row level security;
alter table commercial.sports_manual_payment_entries enable row level security;
alter table commercial.sports_booking_audit_events enable row level security;

commit;

-- REQUIRED BEFORE EXECUTION (not implemented in this draft):
-- A. RPC authorization: authenticated auth.uid(), active tenant + tenant_membership,
--    canonical branch, active branch organization membership, active sports_branch_staff,
--    role/permission, active license + per-operation entitlement, quota and scope.
-- B. Invitation RPC must verify that organization_membership_id belongs to the
--    same user and exact branch_organization_id (resolved from tenant_branches).
--    This cross-row identity match is deliberately enforced by the trusted RPC,
--    not by trusting client-supplied membership IDs. Current public.memberships
--    has no active/revoked state; sports_branch_staff.staff_status is the branch access gate.
-- C. Booking RPC must SELECT the resource FOR UPDATE, then validate status/hours/
--    closures/maintenance/price/quota/conflicts, compare request_fingerprint on
--    idempotency retry, and insert booking + initial event + audit atomically.
-- D. Reschedule must secure new slot before releasing old slot, all in one transaction.
-- E. Price rules must reject ambiguous overlapping active windows.
-- F. Verify actual RLS, table grants and Data API exposure after promotion.
-- G. Test simultaneous overlap: exactly one blocking booking succeeds; adjacent
--    [start,end) intervals both succeed. If lock serialization is insufficient,
--    stop and separately review btree_gist/exclusion constraints.
-- H. Add a reviewed rollback/disable procedure; never cascade-delete booking/audit history.
