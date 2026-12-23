-- Commercial tenant membership identity foundation.
-- Feature branch only. No API grants or permissive RLS policies are added.
-- Access remains denied until owner/reseller/tenant authorization RPCs are reviewed.

begin;

create table if not exists commercial.tenant_memberships (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references commercial.business_tenants(id) on delete restrict,
  user_id uuid not null references auth.users(id) on delete restrict,
  member_role text not null default 'member'
    check (member_role in ('owner','admin','member')),
  membership_status text not null default 'invited'
    check (membership_status in ('invited','active','suspended','revoked')),
  invited_by uuid references auth.users(id) on delete restrict,
  activated_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, user_id),
  check (
    (membership_status = 'active' and activated_at is not null)
    or (membership_status <> 'active')
  )
);

create index if not exists commercial_tenant_memberships_user_status_idx
  on commercial.tenant_memberships(user_id, membership_status, tenant_id);

create unique index if not exists commercial_tenant_memberships_one_active_owner_idx
  on commercial.tenant_memberships(tenant_id)
  where member_role = 'owner' and membership_status = 'active';

alter table commercial.tenant_memberships enable row level security;

drop trigger if exists commercial_tenant_memberships_audit on commercial.tenant_memberships;
create trigger commercial_tenant_memberships_audit
after insert or update or delete on commercial.tenant_memberships
for each row execute function commercial.capture_audit_event();

-- Explicitly keep the entire commercial schema and its tables inaccessible to API roles.
-- Future access must be granted narrowly to reviewed RPCs, not direct table access.
revoke all on schema commercial from anon, authenticated;
revoke all on all tables in schema commercial from anon, authenticated;

-- Tenant, reseller and platform-admin access will be added only with tested RPCs.

commit;
