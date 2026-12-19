-- Commercial multi-tenant SaaS foundation (draft on release branch only).
-- Deliberately isolated from Maaref organizations and Qafla tenants.
-- No client-facing policies or grants are opened in this foundation migration.
-- Access must be added later through audited SECURITY DEFINER RPCs after isolated tests.

create table if not exists public.commercial_tenants (
  id uuid primary key default gen_random_uuid(),
  tenant_key text not null unique
    check (tenant_key ~ '^[a-z0-9][a-z0-9-]{2,47}$'),
  display_name text not null
    check (char_length(trim(display_name)) between 2 and 120),
  tenant_kind text not null
    check (tenant_kind in ('direct_company','reseller')),
  lifecycle_status text not null default 'draft'
    check (lifecycle_status in ('draft','trial','active','suspended','closed')),
  owner_user_id uuid references auth.users(id) on delete restrict,
  created_by uuid references auth.users(id) on delete set null,
  activated_at timestamptz,
  suspended_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (
    (lifecycle_status in ('draft','trial') and activated_at is null)
    or lifecycle_status in ('active','suspended','closed')
  )
);
create index if not exists commercial_tenants_status_idx
  on public.commercial_tenants(lifecycle_status, tenant_kind, created_at desc);

create table if not exists public.commercial_reseller_assignments (
  id uuid primary key default gen_random_uuid(),
  reseller_tenant_id uuid not null references public.commercial_tenants(id) on delete restrict,
  client_tenant_id uuid not null references public.commercial_tenants(id) on delete restrict,
  assignment_status text not null default 'pending'
    check (assignment_status in ('pending','active','paused','ended')),
  collection_method text not null default 'platform_direct'
    check (collection_method in ('platform_direct','reseller_collects','manual_invoice')),
  reseller_commission_bps integer not null default 0
    check (reseller_commission_bps between 0 and 10000),
  assigned_by uuid references auth.users(id) on delete set null,
  starts_at timestamptz not null default now(),
  ends_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (reseller_tenant_id <> client_tenant_id),
  check (ends_at is null or ends_at > starts_at)
);
create unique index if not exists commercial_reseller_one_current_assignment_idx
  on public.commercial_reseller_assignments(client_tenant_id)
  where assignment_status in ('pending','active','paused');
create index if not exists commercial_reseller_assignments_reseller_idx
  on public.commercial_reseller_assignments(reseller_tenant_id, assignment_status);

create table if not exists public.commercial_tenant_memberships (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.commercial_tenants(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  member_role text not null check (member_role in (
    'tenant_owner','company_admin','supervisor','support_agent',
    'merchant_manager','merchant_staff','courier','finance_viewer'
  )),
  membership_status text not null default 'invited'
    check (membership_status in ('invited','active','suspended','revoked')),
  invited_by uuid references auth.users(id) on delete set null,
  activated_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(tenant_id,user_id)
);
create index if not exists commercial_tenant_memberships_user_idx
  on public.commercial_tenant_memberships(user_id, membership_status);
create index if not exists commercial_tenant_memberships_tenant_role_idx
  on public.commercial_tenant_memberships(tenant_id, member_role, membership_status);

create table if not exists public.commercial_tenant_branding (
  tenant_id uuid primary key references public.commercial_tenants(id) on delete cascade,
  app_name text not null check (char_length(trim(app_name)) between 2 and 80),
  logo_url text,
  primary_color text not null default '#202124'
    check (primary_color ~ '^#[0-9A-Fa-f]{6}$'),
  secondary_color text not null default '#F5B400'
    check (secondary_color ~ '^#[0-9A-Fa-f]{6}$'),
  support_phone text,
  support_email text,
  terms_url text,
  privacy_url text,
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);

create table if not exists public.commercial_tenant_domains (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.commercial_tenants(id) on delete cascade,
  hostname text not null unique
    check (hostname = lower(hostname) and hostname !~ '[[:space:]/]'),
  domain_kind text not null default 'custom'
    check (domain_kind in ('platform_subdomain','custom')),
  verification_status text not null default 'pending'
    check (verification_status in ('pending','verified','failed','revoked')),
  verification_token_hash text,
  verified_at timestamptz,
  is_primary boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (verification_status <> 'verified' or verified_at is not null)
);
create unique index if not exists commercial_tenant_one_primary_domain_idx
  on public.commercial_tenant_domains(tenant_id) where is_primary and verification_status='verified';
create index if not exists commercial_tenant_domains_tenant_idx
  on public.commercial_tenant_domains(tenant_id, verification_status);

create table if not exists public.commercial_plans (
  id uuid primary key default gen_random_uuid(),
  plan_code text not null unique
    check (plan_code ~ '^[a-z0-9][a-z0-9_-]{1,47}$'),
  plan_name text not null check (char_length(trim(plan_name)) between 2 and 100),
  billing_period text not null check (billing_period in ('monthly','yearly','custom')),
  price_minor_units bigint not null default 0 check (price_minor_units >= 0),
  currency_code text not null default 'EGP' check (currency_code ~ '^[A-Z]{3}$'),
  is_active boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.commercial_plan_features (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references public.commercial_plans(id) on delete cascade,
  feature_code text not null
    check (feature_code ~ '^[a-z][a-z0-9_.-]{1,79}$'),
  is_enabled boolean not null default false,
  feature_limits jsonb not null default '{}'::jsonb
    check (jsonb_typeof(feature_limits) = 'object'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(plan_id,feature_code)
);

create table if not exists public.commercial_tenant_subscriptions (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.commercial_tenants(id) on delete restrict,
  plan_id uuid not null references public.commercial_plans(id) on delete restrict,
  subscription_status text not null default 'trial'
    check (subscription_status in ('trial','active','past_due','paused','cancelled','expired')),
  starts_at timestamptz not null default now(),
  ends_at timestamptz,
  approved_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (ends_at is null or ends_at > starts_at)
);
create unique index if not exists commercial_tenant_one_current_subscription_idx
  on public.commercial_tenant_subscriptions(tenant_id)
  where subscription_status in ('trial','active','past_due','paused');

create table if not exists public.commercial_tenant_feature_overrides (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.commercial_tenants(id) on delete cascade,
  feature_code text not null
    check (feature_code ~ '^[a-z][a-z0-9_.-]{1,79}$'),
  is_enabled boolean not null,
  feature_limits jsonb not null default '{}'::jsonb
    check (jsonb_typeof(feature_limits) = 'object'),
  reason text not null check (char_length(trim(reason)) between 3 and 500),
  valid_until timestamptz,
  changed_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists commercial_tenant_feature_overrides_lookup_idx
  on public.commercial_tenant_feature_overrides(tenant_id,feature_code,created_at desc);

create table if not exists public.commercial_tenant_audit_log (
  id bigint generated always as identity primary key,
  tenant_id uuid references public.commercial_tenants(id) on delete set null,
  actor_user_id uuid references auth.users(id) on delete set null,
  action_code text not null,
  entity_type text not null,
  entity_id text,
  details jsonb not null default '{}'::jsonb
    check (jsonb_typeof(details) = 'object'),
  created_at timestamptz not null default now()
);
create index if not exists commercial_tenant_audit_log_tenant_idx
  on public.commercial_tenant_audit_log(tenant_id,created_at desc);

-- Deny direct table access. Later migrations must add narrow, audited RPCs
-- and only then grant EXECUTE to authenticated users.
do $$
declare
  t text;
begin
  foreach t in array array[
    'commercial_tenants',
    'commercial_reseller_assignments',
    'commercial_tenant_memberships',
    'commercial_tenant_branding',
    'commercial_tenant_domains',
    'commercial_plans',
    'commercial_plan_features',
    'commercial_tenant_subscriptions',
    'commercial_tenant_feature_overrides',
    'commercial_tenant_audit_log'
  ]
  loop
    execute format('alter table public.%I enable row level security',t);
    execute format('revoke all on public.%I from anon, authenticated',t);
  end loop;
end;
$$;

comment on table public.commercial_tenants is
  'Independent white-label commercial tenants; intentionally separate from Maaref organizations and Qafla tenants.';
comment on table public.commercial_reseller_assignments is
  'Owner-controlled reseller-to-client relationship, including per-reseller collection method and commission.';
comment on table public.commercial_tenant_domains is
  'Custom and platform domains; a hostname must be verified before it can become primary.';
comment on table public.commercial_tenant_audit_log is
  'Append-oriented audit trail for commercial tenant administration; write access is reserved for trusted server functions.';
