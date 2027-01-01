
create table if not exists qafla.ai_agent_settings (
  tenant_id uuid primary key references qafla.tenants(id) on delete cascade,
  enabled boolean not null default true,
  operation_mode text not null default 'hybrid' check (operation_mode = 'hybrid'),
  negotiation_limits jsonb not null default '{"discount_max_percent":0,"allow_price_commitment":false,"allow_schedule_commitment":false,"allow_booking_without_confirmation":false}'::jsonb,
  human_approval_actions text[] not null default array['exceptional_discount','final_booking','payment','refund','contract_change','sensitive_complaint'],
  updated_by uuid references auth.users(id),
  updated_at timestamptz not null default now()
);

create table if not exists qafla.ai_approval_requests (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references qafla.tenants(id) on delete cascade,
  action_type text not null,
  title text not null,
  details jsonb not null default '{}'::jsonb,
  proposed_action jsonb not null default '{}'::jsonb,
  status text not null default 'pending' check (status in ('pending','approved','rejected','cancelled','expired')),
  requested_by uuid references auth.users(id),
  reviewed_by uuid references auth.users(id),
  review_note text,
  created_at timestamptz not null default now(),
  reviewed_at timestamptz,
  expires_at timestamptz
);

create index if not exists ai_approval_requests_tenant_status_created_idx
  on qafla.ai_approval_requests (tenant_id, status, created_at desc);

create table if not exists qafla.ai_action_log (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references qafla.tenants(id) on delete cascade,
  actor_type text not null check (actor_type in ('ai','user','system')),
  action_type text not null,
  summary text not null,
  details jsonb not null default '{}'::jsonb,
  outcome text not null default 'recorded',
  created_at timestamptz not null default now()
);

create index if not exists ai_action_log_tenant_created_idx
  on qafla.ai_action_log (tenant_id, created_at desc);

alter table qafla.ai_agent_settings enable row level security;
alter table qafla.ai_approval_requests enable row level security;
alter table qafla.ai_action_log enable row level security;

drop policy if exists ai_settings_select on qafla.ai_agent_settings;
create policy ai_settings_select on qafla.ai_agent_settings
  for select to authenticated
  using (private.qafla_is_tenant_member(tenant_id));

drop policy if exists ai_settings_insert on qafla.ai_agent_settings;
create policy ai_settings_insert on qafla.ai_agent_settings
  for insert to authenticated
  with check (private.qafla_has_tenant_role(tenant_id, array['owner','admin']));

drop policy if exists ai_settings_update on qafla.ai_agent_settings;
create policy ai_settings_update on qafla.ai_agent_settings
  for update to authenticated
  using (private.qafla_has_tenant_role(tenant_id, array['owner','admin']))
  with check (private.qafla_has_tenant_role(tenant_id, array['owner','admin']));

drop policy if exists ai_approvals_select on qafla.ai_approval_requests;
create policy ai_approvals_select on qafla.ai_approval_requests
  for select to authenticated
  using (private.qafla_is_tenant_member(tenant_id));

drop policy if exists ai_approvals_insert on qafla.ai_approval_requests;
create policy ai_approvals_insert on qafla.ai_approval_requests
  for insert to authenticated
  with check (private.qafla_has_tenant_role(tenant_id, array['owner','admin','manager']));

drop policy if exists ai_approvals_update on qafla.ai_approval_requests;
create policy ai_approvals_update on qafla.ai_approval_requests
  for update to authenticated
  using (private.qafla_has_tenant_role(tenant_id, array['owner','admin','manager']))
  with check (private.qafla_has_tenant_role(tenant_id, array['owner','admin','manager']));

drop policy if exists ai_action_log_select on qafla.ai_action_log;
create policy ai_action_log_select on qafla.ai_action_log
  for select to authenticated
  using (private.qafla_is_tenant_member(tenant_id));

grant select, insert, update on qafla.ai_agent_settings to authenticated;
grant select, insert, update on qafla.ai_approval_requests to authenticated;
grant select on qafla.ai_action_log to authenticated;
