
create table if not exists public.negotiation_ai_policies (
  organization_id uuid primary key references public.organizations(id) on delete cascade,
  enabled boolean not null default true,
  autonomy_mode text not null default 'hybrid' check (autonomy_mode = 'hybrid'),
  allow_auto_counteroffers boolean not null default true,
  allow_auto_schedule_proposals boolean not null default false,
  max_auto_discount_percent numeric(5,2) not null default 0
    check (max_auto_discount_percent >= 0 and max_auto_discount_percent <= 100),
  human_approval_actions text[] not null default array[
    'discount_over_limit','schedule_commitment','final_agreement',
    'payment','refund','contract_change','sensitive_dispute'
  ],
  updated_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.negotiation_ai_approval_requests (
  id uuid primary key default gen_random_uuid(),
  session_id uuid not null references public.negotiation_sessions(id) on delete cascade,
  organization_id uuid not null references public.organizations(id) on delete cascade,
  requested_by uuid references auth.users(id),
  action_type text not null,
  title text not null,
  details jsonb not null default '{}'::jsonb,
  proposed_terms jsonb not null default '{}'::jsonb,
  status text not null default 'pending'
    check (status in ('pending','approved','rejected','cancelled','expired')),
  reviewed_by uuid references auth.users(id),
  review_note text,
  created_at timestamptz not null default now(),
  reviewed_at timestamptz
);

create index if not exists negotiation_ai_approvals_org_status_idx
  on public.negotiation_ai_approval_requests(organization_id,status,created_at desc);
create index if not exists negotiation_ai_approvals_session_idx
  on public.negotiation_ai_approval_requests(session_id,created_at desc);

create table if not exists public.negotiation_ai_audit_log (
  id uuid primary key default gen_random_uuid(),
  session_id uuid references public.negotiation_sessions(id) on delete set null,
  organization_id uuid references public.organizations(id) on delete set null,
  actor_type text not null check (actor_type in ('ai','user','system')),
  actor_user_id uuid references auth.users(id),
  action_type text not null,
  summary text not null,
  details jsonb not null default '{}'::jsonb,
  outcome text not null default 'recorded',
  created_at timestamptz not null default now()
);
create index if not exists negotiation_ai_audit_org_created_idx
  on public.negotiation_ai_audit_log(organization_id,created_at desc);

alter table public.negotiation_ai_policies enable row level security;
alter table public.negotiation_ai_approval_requests enable row level security;
alter table public.negotiation_ai_audit_log enable row level security;

drop policy if exists negotiation_ai_policies_member_read on public.negotiation_ai_policies;
create policy negotiation_ai_policies_member_read on public.negotiation_ai_policies
  for select to authenticated using (private.is_org_member(organization_id));
drop policy if exists negotiation_ai_policies_admin_write on public.negotiation_ai_policies;
create policy negotiation_ai_policies_admin_write on public.negotiation_ai_policies
  for all to authenticated
  using (private.has_org_role(organization_id, array['owner','admin']))
  with check (private.has_org_role(organization_id, array['owner','admin']));

drop policy if exists negotiation_ai_approvals_admin_read on public.negotiation_ai_approval_requests;
create policy negotiation_ai_approvals_admin_read on public.negotiation_ai_approval_requests
  for select to authenticated
  using (private.has_org_role(organization_id, array['owner','admin']));
drop policy if exists negotiation_ai_approvals_admin_update on public.negotiation_ai_approval_requests;
create policy negotiation_ai_approvals_admin_update on public.negotiation_ai_approval_requests
  for update to authenticated
  using (private.has_org_role(organization_id, array['owner','admin']))
  with check (private.has_org_role(organization_id, array['owner','admin']));

drop policy if exists negotiation_ai_audit_member_read on public.negotiation_ai_audit_log;
create policy negotiation_ai_audit_member_read on public.negotiation_ai_audit_log
  for select to authenticated using (
    organization_id is not null and private.is_org_member(organization_id)
  );

grant select, insert, update on public.negotiation_ai_policies to authenticated;
grant select, update on public.negotiation_ai_approval_requests to authenticated;
grant select on public.negotiation_ai_audit_log to authenticated;
