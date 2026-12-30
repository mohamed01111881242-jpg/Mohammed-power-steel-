create table if not exists public.organization_growth_goals (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  created_by uuid not null references auth.users(id) on delete restrict,
  metric_key text not null default 'completed_work',
  target_value integer not null check (target_value between 1 and 10000),
  period_start date not null,
  period_end date not null,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint organization_growth_goals_period_check check (period_end >= period_start),
  constraint organization_growth_goals_metric_check check (metric_key = 'completed_work')
);
create unique index if not exists organization_growth_goals_one_active_metric
  on public.organization_growth_goals (organization_id, metric_key) where is_active = true;
create index if not exists organization_growth_goals_org_period
  on public.organization_growth_goals (organization_id, period_start desc, period_end);
alter table public.organization_growth_goals enable row level security;
drop policy if exists organization_growth_goals_select_members on public.organization_growth_goals;
create policy organization_growth_goals_select_members on public.organization_growth_goals for select to authenticated
using (private.is_org_member(organization_id) or private.is_platform_admin());
drop policy if exists organization_growth_goals_insert_managers on public.organization_growth_goals;
create policy organization_growth_goals_insert_managers on public.organization_growth_goals for insert to authenticated
with check (created_by = (select auth.uid()) and private.has_org_role(organization_id, array['owner','admin','manager']::text[]));
drop policy if exists organization_growth_goals_update_managers on public.organization_growth_goals;
create policy organization_growth_goals_update_managers on public.organization_growth_goals for update to authenticated
using (private.has_org_role(organization_id, array['owner','admin','manager']::text[]))
with check (private.has_org_role(organization_id, array['owner','admin','manager']::text[]));
drop policy if exists organization_growth_goals_delete_managers on public.organization_growth_goals;
create policy organization_growth_goals_delete_managers on public.organization_growth_goals for delete to authenticated
using (private.has_org_role(organization_id, array['owner','admin']::text[]));
comment on table public.organization_growth_goals is
'Self-defined measurable growth goals for an organization; progress is calculated from accepted offers linked to completed service requests.';