-- Test-only compatibility shim for the main-branch replay.
-- The commercial platform is maintained on feature/maaref-commercial-platform,
-- while this replay reconstructs main's schema. These three empty lookup tables
-- preserve the exact relation/column names queried by the checkout entitlement
-- helper so the legacy, unmapped marketplace path can be exercised.
-- This does NOT test commercial tenant entitlement; that requires replaying the
-- commercial branch migrations and is tracked as a separate release gate.
create schema if not exists commercial;

create table if not exists commercial.business_tenants (
  id uuid primary key,
  mapped_organization_id uuid
);

create table if not exists commercial.tenant_organization_links (
  id uuid primary key,
  tenant_id uuid not null,
  organization_id uuid not null,
  unit_type text not null,
  status text not null
);

create table if not exists commercial.tenant_branches (
  id uuid primary key,
  tenant_id uuid not null,
  brand_organization_id uuid not null,
  branch_organization_id uuid not null,
  branch_status text not null
);
