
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
  v_goal_completed integer := 0;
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
  from public.offers o where o.provider_organization_id = p_organization_id;

  select count(*)::integer into v_accepted
  from public.offers o
  where o.provider_organization_id = p_organization_id and o.status in ('accepted','approved');

  select count(*)::integer into v_completed
  from public.offers o
  join public.service_requests r on r.id = o.request_id
  where o.provider_organization_id = p_organization_id
    and o.status in ('accepted','approved') and r.status = 'completed';

  select count(*)::integer, round(avg(pr.rating)::numeric,2)
    into v_reviews, v_rating
  from public.provider_reviews pr
  where pr.provider_organization_id = p_organization_id and pr.is_approved = true;

  select * into v_goal
  from public.organization_growth_goals g
  where g.organization_id = p_organization_id
    and g.metric_key = 'completed_work' and g.is_active = true
    and current_date between g.period_start and g.period_end
  order by g.created_at desc limit 1;

  if v_goal.id is not null then
    select count(*)::integer into v_goal_completed
    from public.offers o
    join public.service_requests r on r.id = o.request_id
    where o.provider_organization_id = p_organization_id
      and o.status in ('accepted','approved')
      and r.status = 'completed'
      and r.updated_at::date between v_goal.period_start and v_goal.period_end;
  end if;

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
      'progress_value',v_goal_completed,
      'progress_percent',least(100,round((v_goal_completed::numeric / nullif(v_goal.target_value,0))*100,1))
    ) end,
    'as_of', now()
  );
end;
$function$;
revoke all on function public.get_maaref_exchange_snapshot(uuid) from public, anon;
grant execute on function public.get_maaref_exchange_snapshot(uuid) to authenticated;
