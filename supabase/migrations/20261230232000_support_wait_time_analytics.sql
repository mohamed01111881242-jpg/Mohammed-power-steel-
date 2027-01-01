-- Track cumulative waiting time and report support handling time net of pauses.
alter table public.support_cases
  add column if not exists sla_total_paused_seconds bigint not null default 0;

alter table public.support_cases
  drop constraint if exists support_cases_sla_total_paused_seconds_check;
alter table public.support_cases
  add constraint support_cases_sla_total_paused_seconds_check
  check (sla_total_paused_seconds >= 0);

create or replace function private.apply_support_case_sla_pause_resume()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_waiting boolean;
  v_was_waiting boolean;
  v_remaining integer;
  v_pause_seconds bigint;
begin
  v_waiting := new.status in ('waiting_requester','waiting_internal');
  v_was_waiting := old.status in ('waiting_requester','waiting_internal');
  new.sla_total_paused_seconds := coalesce(old.sla_total_paused_seconds,0);

  if v_waiting then
    if not v_was_waiting then
      v_remaining := case
        when old.sla_due_at is null then null
        else greatest(0,ceil(extract(epoch from (old.sla_due_at-now())))::integer)
      end;
      new.sla_remaining_seconds := v_remaining;
      new.sla_paused_at := now();
    else
      new.sla_remaining_seconds := old.sla_remaining_seconds;
      new.sla_paused_at := coalesce(old.sla_paused_at,now());
    end if;
    new.sla_due_at := null;
    return new;
  end if;

  if v_was_waiting then
    v_pause_seconds := case when old.sla_paused_at is null then 0
      else greatest(0,floor(extract(epoch from (now()-old.sla_paused_at)))::bigint) end;
    new.sla_total_paused_seconds := coalesce(old.sla_total_paused_seconds,0)+v_pause_seconds;

    if old.sla_remaining_seconds is not null then
      new.sla_due_at := now()+make_interval(secs=>old.sla_remaining_seconds);
    elsif new.status not in ('resolved','closed') then
      select p.response_minutes*60 into v_remaining
      from public.support_sla_policies p
      where p.priority=coalesce(new.priority,'normal');
      new.sla_due_at := now()+make_interval(secs=>coalesce(v_remaining,
        case coalesce(new.priority,'normal') when 'urgent' then 300 when 'high' then 900 when 'low' then 3600 else 1800 end));
    else
      new.sla_due_at := null;
    end if;
    new.sla_remaining_seconds := null;
    new.sla_paused_at := null;
  elsif new.status in ('resolved','closed') then
    new.sla_due_at := null;
    new.sla_remaining_seconds := null;
    new.sla_paused_at := null;
  end if;

  return new;
end;
$function$;

drop function if exists public.support_get_quality_metrics(timestamptz);
create function public.support_get_quality_metrics(p_since timestamptz default now()-interval '30 days')
returns table(
  sector text,
  case_count bigint,
  resolved_count bigint,
  avg_first_response_minutes numeric,
  avg_resolution_minutes numeric,
  transfer_count bigint,
  total_wait_minutes numeric,
  avg_active_resolution_minutes numeric,
  overdue_open_count bigint
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null or not public.admin_check_platform_permission('support.manage') then
    raise exception 'Support manage permission required' using errcode='42501';
  end if;

  return query
  select
    c.sector,
    count(*)::bigint,
    count(*) filter(where c.status in ('resolved','closed'))::bigint,
    round(avg(extract(epoch from(c.first_response_at-c.created_at))/60)::numeric,1),
    round(avg(extract(epoch from(coalesce(c.resolved_at,c.closed_at)-c.created_at))/60)::numeric,1),
    (select count(*) from public.support_case_assignment_history h
      where h.case_id in(select c2.id from public.support_cases c2
        where c2.sector=c.sector and c2.created_at>=p_since)
        and h.action='transferred')::bigint,
    round(avg((coalesce(c.sla_total_paused_seconds,0)
      + case when c.sla_paused_at is not null
        then greatest(0,extract(epoch from(now()-c.sla_paused_at))) else 0 end)/60)::numeric,1),
    round(avg(case when coalesce(c.resolved_at,c.closed_at) is not null
      then greatest(0,extract(epoch from(coalesce(c.resolved_at,c.closed_at)-c.created_at))
        - coalesce(c.sla_total_paused_seconds,0))/60 end)::numeric,1),
    count(*) filter(where c.status not in ('resolved','closed')
      and c.sla_due_at is not null and c.sla_due_at<=now())::bigint
  from public.support_cases c
  where c.created_at>=p_since
  group by c.sector
  order by c.sector;
end;
$function$;

revoke all on function public.support_get_quality_metrics(timestamptz) from public,anon;
grant execute on function public.support_get_quality_metrics(timestamptz) to authenticated;
