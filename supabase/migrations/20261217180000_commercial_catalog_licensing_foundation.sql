-- Commercial tenant, reseller, catalog and licensing foundation.
-- Feature branch only. Intentionally not applied to any Supabase database.
-- No client grants or RLS policies are added in this scaffold: access remains denied
-- until dedicated authorization RPCs and policy tests are implemented.

begin;

create schema if not exists commercial;

create table if not exists commercial.products (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[a-z][a-z0-9_]{1,63}$'),
  name text not null check (char_length(btrim(name)) between 2 and 120),
  description text not null default '',
  product_kind text not null default 'module'
    check (product_kind in ('platform','module','standalone','bundle','integration')),
  lifecycle_status text not null default 'planned'
    check (lifecycle_status in ('planned','in_development','pilot','available','retired')),
  owner_controlled boolean not null default true,
  version text not null default '1.0.0',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists commercial.product_plans (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references commercial.products(id) on delete restrict,
  code text not null,
  name text not null check (char_length(btrim(name)) between 2 and 120),
  currency text not null default 'EGP' check (currency ~ '^[A-Z]{3}$'),
  price numeric(12,2) not null default 0 check (price >= 0),
  billing_period text not null default 'monthly'
    check (billing_period in ('monthly','quarterly','yearly','one_time','custom')),
  is_active boolean not null default false,
  terms_snapshot jsonb not null default '{}'::jsonb
    check (jsonb_typeof(terms_snapshot) = 'object'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(product_id, code),
  unique(id, product_id)
);

create table if not exists commercial.plan_entitlements (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references commercial.product_plans(id) on delete restrict,
  entitlement_key text not null check (entitlement_key ~ '^[a-z][a-z0-9_.-]{1,95}$'),
  entitlement_value jsonb not null,
  created_at timestamptz not null default now(),
  unique(plan_id, entitlement_key)
);

create table if not exists commercial.resellers (
  id uuid primary key default gen_random_uuid(),
  owner_user_id uuid not null references auth.users(id) on delete restrict,
  legal_name text not null check (char_length(btrim(legal_name)) between 2 and 180),
  status text not null default 'pending'
    check (status in ('pending','active','suspended','terminated')),
  collection_mode text not null
    check (collection_mode in ('central','reseller')),
  contract_starts_at timestamptz,
  contract_ends_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (contract_ends_at is null or contract_starts_at is null or contract_ends_at > contract_starts_at)
);

create table if not exists commercial.reseller_product_grants (
  id uuid primary key default gen_random_uuid(),
  reseller_id uuid not null references commercial.resellers(id) on delete restrict,
  product_id uuid not null references commercial.products(id) on delete restrict,
  max_business_tenants integer not null default 0 check (max_business_tenants >= 0),
  max_discount_percent numeric(5,2) not null default 0
    check (max_discount_percent between 0 and 100),
  may_set_customer_price boolean not null default false,
  valid_from timestamptz not null default now(),
  valid_until timestamptz,
  granted_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  check (valid_until is null or valid_until > valid_from),
  unique(reseller_id, product_id, valid_from)
);

create table if not exists commercial.business_tenants (
  id uuid primary key default gen_random_uuid(),
  display_name text not null check (char_length(btrim(display_name)) between 2 and 180),
  source_type text not null check (source_type in ('direct','reseller')),
  reseller_id uuid references commercial.resellers(id) on delete restrict,
  created_by uuid not null references auth.users(id) on delete restrict,
  status text not null default 'pending'
    check (status in ('pending','active','suspended','closed')),
  contact_email text,
  contact_phone text,
  mapped_organization_id uuid references public.organizations(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((source_type = 'direct' and reseller_id is null) or
         (source_type = 'reseller' and reseller_id is not null))
);

create index if not exists commercial_business_tenants_reseller_idx
  on commercial.business_tenants(reseller_id, created_at desc);
create index if not exists commercial_business_tenants_status_idx
  on commercial.business_tenants(status, created_at desc);

create table if not exists commercial.tenant_licenses (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references commercial.business_tenants(id) on delete restrict,
  product_id uuid not null references commercial.products(id) on delete restrict,
  plan_id uuid not null,
  reseller_id uuid references commercial.resellers(id) on delete restrict,
  status text not null default 'pending'
    check (status in ('pending','trialing','active','grace','suspended','expired','cancelled')),
  starts_at timestamptz,
  ends_at timestamptz,
  grace_ends_at timestamptz,
  currency text not null check (currency ~ '^[A-Z]{3}$'),
  purchased_price numeric(12,2) not null check (purchased_price >= 0),
  collection_mode_snapshot text not null
    check (collection_mode_snapshot in ('central','reseller','direct')),
  contract_snapshot jsonb not null default '{}'::jsonb
    check (jsonb_typeof(contract_snapshot) = 'object'),
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key(plan_id, product_id)
    references commercial.product_plans(id, product_id) on delete restrict,
  check (ends_at is null or starts_at is null or ends_at > starts_at),
  check (grace_ends_at is null or ends_at is null or grace_ends_at >= ends_at)
);

create index if not exists commercial_tenant_licenses_tenant_idx
  on commercial.tenant_licenses(tenant_id, created_at desc);
create index if not exists commercial_tenant_licenses_status_idx
  on commercial.tenant_licenses(status, ends_at);

create table if not exists commercial.license_entitlements (
  id uuid primary key default gen_random_uuid(),
  license_id uuid not null references commercial.tenant_licenses(id) on delete restrict,
  entitlement_key text not null check (entitlement_key ~ '^[a-z][a-z0-9_.-]{1,95}$'),
  entitlement_value jsonb not null,
  source_plan_entitlement_id uuid references commercial.plan_entitlements(id) on delete set null,
  created_at timestamptz not null default now(),
  unique(license_id, entitlement_key)
);

create table if not exists commercial.audit_log (
  id bigint generated always as identity primary key,
  actor_user_id uuid references auth.users(id) on delete set null,
  action text not null,
  entity_table text not null,
  entity_id uuid,
  occurred_at timestamptz not null default now(),
  metadata jsonb not null default '{}'::jsonb
    check (jsonb_typeof(metadata) = 'object')
);

create index if not exists commercial_audit_log_entity_idx
  on commercial.audit_log(entity_table, entity_id, occurred_at desc);

-- All commercial tables are private by default. RLS is enabled without permissive
-- policies and no API grants are issued until the authorization layer is reviewed.
alter table commercial.products enable row level security;
alter table commercial.product_plans enable row level security;
alter table commercial.plan_entitlements enable row level security;
alter table commercial.resellers enable row level security;
alter table commercial.reseller_product_grants enable row level security;
alter table commercial.business_tenants enable row level security;
alter table commercial.tenant_licenses enable row level security;
alter table commercial.license_entitlements enable row level security;
alter table commercial.audit_log enable row level security;

create or replace function commercial.capture_audit_event()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, commercial
as $$
declare
  v_id uuid;
  v_action text;
begin
  if tg_op = 'DELETE' then
    v_id := old.id;
    v_action := lower(tg_table_name) || '.deleted';
  elsif tg_op = 'INSERT' then
    v_id := new.id;
    v_action := lower(tg_table_name) || '.created';
  else
    v_id := new.id;
    v_action := lower(tg_table_name) || '.updated';
  end if;

  insert into commercial.audit_log(actor_user_id, action, entity_table, entity_id, metadata)
  values (
    auth.uid(),
    v_action,
    tg_table_name,
    v_id,
    jsonb_build_object('operation', tg_op)
  );

  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;

revoke all on function commercial.capture_audit_event() from public, anon, authenticated;

drop trigger if exists commercial_products_audit on commercial.products;
create trigger commercial_products_audit after insert or update or delete on commercial.products
for each row execute function commercial.capture_audit_event();
drop trigger if exists commercial_plans_audit on commercial.product_plans;
create trigger commercial_plans_audit after insert or update or delete on commercial.product_plans
for each row execute function commercial.capture_audit_event();
drop trigger if exists commercial_resellers_audit on commercial.resellers;
create trigger commercial_resellers_audit after insert or update or delete on commercial.resellers
for each row execute function commercial.capture_audit_event();
drop trigger if exists commercial_reseller_grants_audit on commercial.reseller_product_grants;
create trigger commercial_reseller_grants_audit after insert or update or delete on commercial.reseller_product_grants
for each row execute function commercial.capture_audit_event();
drop trigger if exists commercial_tenants_audit on commercial.business_tenants;
create trigger commercial_tenants_audit after insert or update or delete on commercial.business_tenants
for each row execute function commercial.capture_audit_event();
drop trigger if exists commercial_licenses_audit on commercial.tenant_licenses;
create trigger commercial_licenses_audit after insert or update or delete on commercial.tenant_licenses
for each row execute function commercial.capture_audit_event();

drop trigger if exists commercial_plan_entitlements_audit on commercial.plan_entitlements;
create trigger commercial_plan_entitlements_audit after insert or update or delete on commercial.plan_entitlements
for each row execute function commercial.capture_audit_event();
drop trigger if exists commercial_tenant_licenses_audit on commercial.tenant_licenses;
create trigger commercial_tenant_licenses_audit after insert or update or delete on commercial.tenant_licenses
for each row execute function commercial.capture_audit_event();
drop trigger if exists commercial_license_entitlements_audit on commercial.license_entitlements;
create trigger commercial_license_entitlements_audit after insert or update or delete on commercial.license_entitlements
for each row execute function commercial.capture_audit_event();

create or replace function commercial.prevent_audit_log_mutation()
returns trigger
language plpgsql
set search_path = pg_catalog
as $$
begin
  raise exception 'commercial.audit_log is append-only';
end;
$$;
revoke all on function commercial.prevent_audit_log_mutation() from public, anon, authenticated;

drop trigger if exists commercial_audit_log_no_update_delete on commercial.audit_log;
create trigger commercial_audit_log_no_update_delete
before update or delete on commercial.audit_log
for each row execute function commercial.prevent_audit_log_mutation();

commit;
