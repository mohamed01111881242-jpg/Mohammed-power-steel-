-- Canonicalize the platform-admin audit table already used by staff-management RPCs.
-- Production currently has this table, but its creation was missing from the tracked migration chain.
begin;

create table if not exists public.platform_admin_audit_log (
  id uuid primary key default gen_random_uuid(),
  actor_user_id uuid not null references auth.users(id),
  action text not null,
  entity_type text not null,
  entity_id uuid,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

alter table public.platform_admin_audit_log enable row level security;

drop policy if exists platform_admin_audit_read on public.platform_admin_audit_log;
create policy platform_admin_audit_read
  on public.platform_admin_audit_log
  for select to authenticated
  using (private.is_platform_admin());

revoke all on public.platform_admin_audit_log from anon, authenticated;
grant select on public.platform_admin_audit_log to authenticated;
grant all on public.platform_admin_audit_log to service_role;

commit;
