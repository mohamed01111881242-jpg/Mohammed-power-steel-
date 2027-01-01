
create or replace function public.support_get_assignment_history(p_case_id uuid)
returns table(from_user_id uuid,from_name text,to_user_id uuid,to_name text,actor_user_id uuid,action text,reason text,created_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
declare v_assigned uuid; v_manager boolean;
begin
  select assigned_to into v_assigned from public.support_cases where id=p_case_id;
  if not found then raise exception 'Support case not found'; end if;
  v_manager:=public.admin_check_platform_permission('support.manage');
  if auth.uid() is distinct from v_assigned and not v_manager then
    raise exception 'Not authorized to view assignment history' using errcode='42501';
  end if;
  return query
  select h.from_user_id,coalesce(fp.full_name,''),h.to_user_id,coalesce(tp.full_name,''),
         h.actor_user_id,h.action,h.reason,h.created_at
  from public.support_case_assignment_history h
  left join public.profiles fp on fp.id=h.from_user_id
  left join public.profiles tp on tp.id=h.to_user_id
  where h.case_id=p_case_id order by h.created_at;
end;
$$;
revoke all on function public.support_get_assignment_history(uuid) from public,anon;
grant execute on function public.support_get_assignment_history(uuid) to authenticated;

create or replace function public.support_get_quality_metrics(p_since timestamptz default now()-interval '30 days')
returns table(sector text,case_count bigint,resolved_count bigint,avg_first_response_minutes numeric,avg_resolution_minutes numeric,transfer_count bigint)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if auth.uid() is null or not public.admin_check_platform_permission('support.manage') then
    raise exception 'Support manage permission required' using errcode='42501';
  end if;
  return query
  select c.sector,count(*)::bigint,
         count(*) filter(where c.status in ('resolved','closed'))::bigint,
         round(avg(extract(epoch from (c.first_response_at-c.created_at))/60)::numeric,1),
         round(avg(extract(epoch from (c.resolved_at-c.created_at))/60)::numeric,1),
         (select count(*) from public.support_case_assignment_history h where h.case_id in
           (select c2.id from public.support_cases c2 where c2.sector=c.sector and c2.created_at>=p_since)
           and h.action='transferred')::bigint
  from public.support_cases c
  where c.created_at>=p_since
  group by c.sector order by c.sector;
end;
$$;
revoke all on function public.support_get_quality_metrics(timestamptz) from public,anon;
grant execute on function public.support_get_quality_metrics(timestamptz) to authenticated;
