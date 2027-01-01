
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
  on public.organization_growth_goals (organization_id, metric_key)
  where is_active = true;

create index if not exists organization_growth_goals_org_period
  on public.organization_growth_goals (organization_id, period_start desc, period_end);

alter table public.organization_growth_goals enable row level security;

drop policy if exists organization_growth_goals_select_members on public.organization_growth_goals;
create policy organization_growth_goals_select_members
on public.organization_growth_goals for select to authenticated
using (private.is_org_member(organization_id) or private.is_platform_admin());

drop policy if exists organization_growth_goals_insert_managers on public.organization_growth_goals;
create policy organization_growth_goals_insert_managers
on public.organization_growth_goals for insert to authenticated
with check (
  created_by = (select auth.uid())
  and private.has_org_role(organization_id, array['owner','admin','manager']::text[])
);

drop policy if exists organization_growth_goals_update_managers on public.organization_growth_goals;
create policy organization_growth_goals_update_managers
on public.organization_growth_goals for update to authenticated
using (private.has_org_role(organization_id, array['owner','admin','manager']::text[]))
with check (private.has_org_role(organization_id, array['owner','admin','manager']::text[]));

drop policy if exists organization_growth_goals_delete_managers on public.organization_growth_goals;
create policy organization_growth_goals_delete_managers
on public.organization_growth_goals for delete to authenticated
using (private.has_org_role(organization_id, array['owner','admin']::text[]));

create or replace function public.get_maaref_exchange_snapshot(p_organization_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_user uuid := (select auth.uid());
  v_goal public.organization_growth_goals%rowtype;
  v_completed integer := 0;
  v_accepted integer := 0;
  v_sent integer := 0;
  v_reviews integer := 0;
  v_rating numeric := null;
begin
  if v_user is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if not private.is_org_member(p_organization_id) then
    raise exception 'Organization membership required' using errcode = '42501';
  end if;

  select count(*)::integer into v_sent
  from public.offers o
  where o.provider_organization_id = p_organization_id;

  select count(*)::integer into v_accepted
  from public.offers o
  where o.provider_organization_id = p_organization_id
    and o.status in ('accepted','approved');

  select count(*)::integer into v_completed
  from public.offers o
  join public.service_requests r on r.id = o.request_id
  where o.provider_organization_id = p_organization_id
    and o.status in ('accepted','approved')
    and r.status = 'completed';

  select count(*)::integer, round(avg(pr.rating)::numeric,2)
    into v_reviews, v_rating
  from public.provider_reviews pr
  where pr.provider_organization_id = p_organization_id
    and pr.is_approved = true;

  select * into v_goal
  from public.organization_growth_goals g
  where g.organization_id = p_organization_id
    and g.metric_key = 'completed_work'
    and g.is_active = true
    and current_date between g.period_start and g.period_end
  order by g.created_at desc
  limit 1;

  return jsonb_build_object(
    'organization_id', p_organization_id,
    'offers_sent', v_sent,
    'offers_accepted', v_accepted,
    'completed_work', v_completed,
    'rating_count', v_reviews,
    'rating_avg', v_rating,
    'goal', case when v_goal.id is null then null else jsonb_build_object(
      'id',v_goal.id,'metric_key',v_goal.metric_key,'target_value',v_goal.target_value,
      'period_start',v_goal.period_start,'period_end',v_goal.period_end,
      'progress_value',v_completed,
      'progress_percent',least(100,round((v_completed::numeric / nullif(v_goal.target_value,0))*100,1))
    ) end,
    'as_of', now()
  );
end;
$function$;

revoke all on function public.get_maaref_exchange_snapshot(uuid) from public, anon;
grant execute on function public.get_maaref_exchange_snapshot(uuid) to authenticated;

comment on table public.organization_growth_goals is
'Self-defined measurable growth goals for an organization; progress is calculated from accepted offers linked to completed service requests.';
