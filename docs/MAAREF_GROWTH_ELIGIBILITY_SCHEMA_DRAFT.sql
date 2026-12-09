-- DRAFT ONLY — DO NOT RUN AGAINST PRODUCTION.
-- Prepared after read-only schema inspection on 2026-12-10.
-- IMPORTANT: New public tables are not automatically exposed by the Supabase Data API on current projects.
-- After approval, explicitly configure the API exposed-table allowlist for only the required tables;
-- do not expose these tables to anon. GRANT + RLS remain mandatory and are not replaced by exposure settings.
-- Before promotion to a migration: reconcile migration history, verify helper-function
-- ownership/grants, run security review, then test in a disposable Supabase branch.

create table if not exists public.growth_eligibility_cycles (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  sector_key text not null,
  measurement_start date not null,
  measurement_end date not null,
  rubric_version text not null,
  status text not null default 'collecting'
    check (status in ('collecting','submitted','under_review','needs_information',
      'eligible_for_growth_review','not_qualified','appealed','closed')),
  score numeric(5,2) check (score is null or score between 0 and 100),
  threshold numeric(5,2) check (threshold is null or threshold between 0 and 100),
  decision_note text,
  opened_by uuid references auth.users(id) on delete set null,
  decided_by uuid references auth.users(id) on delete set null,
  decided_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (measurement_end >= measurement_start),
  check ((status not in ('eligible_for_growth_review','not_qualified')) or
         (score is not null and threshold is not null and decided_by is not null and decided_at is not null))
);

create index if not exists growth_eligibility_cycles_org_period_idx
  on public.growth_eligibility_cycles(organization_id, measurement_end desc);
create index if not exists growth_eligibility_cycles_status_idx
  on public.growth_eligibility_cycles(status, created_at desc);

create table if not exists public.growth_eligibility_metrics (
  id uuid primary key default gen_random_uuid(),
  cycle_id uuid not null references public.growth_eligibility_cycles(id) on delete cascade,
  metric_key text not null,
  metric_label text not null,
  weight numeric(5,2) not null check (weight >= 0 and weight <= 100),
  target_value jsonb,
  observed_value jsonb,
  score numeric(5,2) check (score is null or score between 0 and 100),
  source_kind text not null check (source_kind in ('platform_event','approved_review','uploaded_document','external_verified','manual_declaration')),
  source_reference text,
  source_as_of timestamptz,
  evidence_status text not null default 'missing'
    check (evidence_status in ('missing','pending','verified','rejected','not_applicable')),
  evidence_note text,
  verified_by uuid references auth.users(id) on delete set null,
  verified_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(cycle_id, metric_key),
  check ((evidence_status <> 'verified') or (verified_by is not null and verified_at is not null))
);

create index if not exists growth_eligibility_metrics_cycle_idx
  on public.growth_eligibility_metrics(cycle_id, metric_key);

-- Append-only decision/audit trail. Client roles receive SELECT only.
create table if not exists public.growth_eligibility_reviews (
  id uuid primary key default gen_random_uuid(),
  cycle_id uuid not null references public.growth_eligibility_cycles(id) on delete restrict,
  action text not null check (action in ('submitted','assigned','requested_information','evidence_verified',
    'score_recorded','decision_eligible','decision_not_qualified','appeal_opened','appeal_resolved','closed')),
  previous_status text,
  new_status text,
  score_snapshot numeric(5,2) check (score_snapshot is null or score_snapshot between 0 and 100),
  reviewer_id uuid references auth.users(id) on delete set null,
  note text,
  created_at timestamptz not null default now()
);
create index if not exists growth_eligibility_reviews_cycle_idx
  on public.growth_eligibility_reviews(cycle_id, created_at desc);

create table if not exists public.growth_eligibility_objections (
  id uuid primary key default gen_random_uuid(),
  cycle_id uuid not null references public.growth_eligibility_cycles(id) on delete restrict,
  opened_by uuid not null references auth.users(id) on delete restrict,
  reason text not null check (length(trim(reason)) between 10 and 4000),
  status text not null default 'open' check (status in ('open','under_review','upheld','rejected','withdrawn')),
  resolution_note text,
  resolved_by uuid references auth.users(id) on delete set null,
  resolved_at timestamptz,
  created_at timestamptz not null default now(),
  check ((status not in ('upheld','rejected')) or (resolved_by is not null and resolved_at is not null))
);
create index if not exists growth_eligibility_objections_cycle_idx
  on public.growth_eligibility_objections(cycle_id, created_at desc);

alter table public.growth_eligibility_cycles enable row level security;
alter table public.growth_eligibility_metrics enable row level security;
alter table public.growth_eligibility_reviews enable row level security;
alter table public.growth_eligibility_objections enable row level security;

-- Remove default broad access; only authenticated members/admins get the scoped access below.
revoke all on public.growth_eligibility_cycles, public.growth_eligibility_metrics,
  public.growth_eligibility_reviews, public.growth_eligibility_objections from anon, authenticated;

grant select on public.growth_eligibility_cycles, public.growth_eligibility_metrics,
  public.growth_eligibility_reviews, public.growth_eligibility_objections to authenticated;
grant insert, update on public.growth_eligibility_cycles, public.growth_eligibility_metrics to authenticated;
grant insert on public.growth_eligibility_reviews to authenticated;
grant insert on public.growth_eligibility_objections to authenticated;
grant update (status, resolution_note, resolved_by, resolved_at)
  on public.growth_eligibility_objections to authenticated;

-- Cycles: providers may read only cycles for organizations they belong to.
drop policy if exists growth_cycles_read_member_or_admin on public.growth_eligibility_cycles;
create policy growth_cycles_read_member_or_admin on public.growth_eligibility_cycles
  for select to authenticated
  using (private.is_platform_admin() or private.is_org_member(organization_id));
drop policy if exists growth_cycles_admin_insert on public.growth_eligibility_cycles;
create policy growth_cycles_admin_insert on public.growth_eligibility_cycles
  for insert to authenticated with check (private.is_platform_admin());
drop policy if exists growth_cycles_admin_update on public.growth_eligibility_cycles;
create policy growth_cycles_admin_update on public.growth_eligibility_cycles
  for update to authenticated using (private.is_platform_admin())
  with check (private.is_platform_admin());

-- Metric detail inherits access from its parent cycle; only platform admins write.
drop policy if exists growth_metrics_read_member_or_admin on public.growth_eligibility_metrics;
create policy growth_metrics_read_member_or_admin on public.growth_eligibility_metrics
  for select to authenticated using (
    exists (select 1 from public.growth_eligibility_cycles c
      where c.id = cycle_id and (private.is_platform_admin() or private.is_org_member(c.organization_id)))
  );
drop policy if exists growth_metrics_admin_insert on public.growth_eligibility_metrics;
create policy growth_metrics_admin_insert on public.growth_eligibility_metrics
  for insert to authenticated with check (private.is_platform_admin());
drop policy if exists growth_metrics_admin_update on public.growth_eligibility_metrics;
create policy growth_metrics_admin_update on public.growth_eligibility_metrics
  for update to authenticated using (private.is_platform_admin())
  with check (private.is_platform_admin());

-- Audit rows are visible to the affected organization and platform admins; insert only by admins.
drop policy if exists growth_reviews_read_member_or_admin on public.growth_eligibility_reviews;
create policy growth_reviews_read_member_or_admin on public.growth_eligibility_reviews
  for select to authenticated using (
    private.is_platform_admin() or exists (
      select 1 from public.growth_eligibility_cycles c
      where c.id = cycle_id and private.is_org_member(c.organization_id)
    )
  );
drop policy if exists growth_reviews_admin_insert on public.growth_eligibility_reviews;
create policy growth_reviews_admin_insert on public.growth_eligibility_reviews
  for insert to authenticated with check (private.is_platform_admin());

-- Providers may file objections only for their own organization's cycle.
drop policy if exists growth_objections_read_member_or_admin on public.growth_eligibility_objections;
create policy growth_objections_read_member_or_admin on public.growth_eligibility_objections
  for select to authenticated using (
    private.is_platform_admin() or exists (
      select 1 from public.growth_eligibility_cycles c
      where c.id = cycle_id and private.is_org_member(c.organization_id)
    )
  );
drop policy if exists growth_objections_insert_member on public.growth_eligibility_objections;
create policy growth_objections_insert_member on public.growth_eligibility_objections
  for insert to authenticated with check (
    opened_by = (select auth.uid()) and exists (
      select 1 from public.growth_eligibility_cycles c
      where c.id = cycle_id and private.is_org_member(c.organization_id)
    )
  );
drop policy if exists growth_objections_admin_update on public.growth_eligibility_objections;
create policy growth_objections_admin_update on public.growth_eligibility_objections
  for update to authenticated using (private.is_platform_admin())
  with check (private.is_platform_admin());

-- Important product boundary:
-- eligible_for_growth_review means eligible for a human/legal review only.
-- It is NOT a public offer, security, investment approval, financial promotion,
-- subscription, fund transfer, or promise of return.
