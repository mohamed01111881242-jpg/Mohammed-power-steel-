-- Admin-only historical courier reward trends, limited to one selected group and date range.
create or replace function public.admin_get_courier_reward_trends(
  p_group_id uuid,
  p_from date,
  p_to date
)
returns table(
  campaign_id uuid,
  campaign_name text,
  period_type text,
  period_start timestamptz,
  period_end timestamptz,
  courier_user_id uuid,
  courier_name text,
  rank_position bigint,
  group_result_count bigint,
  tier text,
  score numeric,
  completed_deliveries integer,
  attendance_days integer,
  average_response_seconds numeric,
  average_delivery_seconds numeric,
  reward_egp numeric,
  award_status text
)
language plpgsql
stable
security definer
set search_path=''
as $$
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
  end if;
  if p_group_id is null or p_from is null or p_to is null or p_to<p_from
     or p_to-p_from>366 then
    raise exception 'حدد مجموعة وفترة صحيحة لا تتجاوز 366 يومًا' using errcode='22023';
  end if;
  if not exists(select 1 from public.courier_zone_groups g where g.id=p_group_id) then
    raise exception 'مجموعة المندوبين غير موجودة' using errcode='P0002';
  end if;
  return query
  with source_rows as (
    select
      c.id as cid,c.name as cname,c.period_type,c.starts_at,c.ends_at,
      a.courier_user_id,a.tier,a.score,a.completed_deliveries,a.attendance_days,
      a.average_response_seconds,a.average_delivery_seconds,a.reward_egp,a.status,
      coalesce(
        nullif(trim(u.raw_user_meta_data->>'display_name'),''),
        nullif(trim(u.raw_user_meta_data->>'full_name'),''),
        'مندوب '||right(a.courier_user_id::text,6)
      ) as display_name
    from public.courier_admin_reward_campaigns c
    join public.courier_admin_reward_awards a on a.campaign_id=c.id
    join auth.users u on u.id=a.courier_user_id
    where c.group_id=p_group_id
      and c.starts_at::date>=p_from
      and c.ends_at::date<=p_to
  ), ranked as (
    select s.*,
      row_number() over(partition by s.cid order by s.score desc nulls last,
        s.completed_deliveries desc,s.average_response_seconds asc nulls last,
        s.average_delivery_seconds asc nulls last,s.courier_user_id) as rank_no,
      count(*) over(partition by s.cid) as result_count
    from source_rows s
  )
  select r.cid,r.cname,r.period_type,r.starts_at,r.ends_at,
    r.courier_user_id,r.display_name,r.rank_no,r.result_count,r.tier,r.score,
    r.completed_deliveries,r.attendance_days,r.average_response_seconds,
    r.average_delivery_seconds,r.reward_egp,r.status
  from ranked r
  order by r.starts_at desc,r.cname,r.rank_no;
end;
$$;
revoke all on function public.admin_get_courier_reward_trends(uuid,date,date) from public,anon;
grant execute on function public.admin_get_courier_reward_trends(uuid,date,date) to authenticated;
comment on function public.admin_get_courier_reward_trends(uuid,date,date) is
  'Platform-admin-only read report of evaluated courier reward results across campaigns for one group and date range.';
notify pgrst,'reload schema';
