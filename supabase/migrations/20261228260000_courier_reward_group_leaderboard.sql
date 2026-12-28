-- Read-only reward leaderboard with strict group/supervisor scoping.
create or replace function public.get_courier_reward_group_leaderboard(p_campaign_id uuid)
returns table(
  campaign_id uuid,
  group_id uuid,
  group_name text,
  rank_position bigint,
  group_total_count bigint,
  courier_name text,
  completed_deliveries integer,
  attendance_days integer,
  tier text,
  score numeric,
  average_response_seconds numeric,
  average_delivery_seconds numeric,
  reward_egp numeric,
  award_status text,
  is_current_user boolean
)
language plpgsql
stable
security definer
set search_path=''
as $$
declare
  c public.courier_admin_reward_campaigns%rowtype;
  v_admin boolean:=false;
  v_supervisor boolean:=false;
  v_member boolean:=false;
begin
  if auth.uid() is null then
    raise exception 'يجب تسجيل الدخول' using errcode='42501';
  end if;
  select * into c
  from public.courier_admin_reward_campaigns
  where id=p_campaign_id;
  if c.id is null then
    raise exception 'فترة المكافأة غير موجودة' using errcode='P0002';
  end if;

  v_admin:=private.is_platform_admin();
  select exists(
    select 1 from public.courier_zone_groups g
    where g.id=c.group_id and g.supervisor_user_id=auth.uid()
  ) into v_supervisor;

  if c.courier_source='company' then
    select exists(
      select 1 from public.courier_zone_group_members gm
      join public.memberships ms on ms.user_id=gm.user_id
      where gm.group_id=c.group_id and gm.user_id=auth.uid()
        and ms.organization_id=c.organization_id and ms.member_role='staff'
    ) into v_member;
  else
    select exists(
      select 1 from public.courier_zone_group_members gm
      join public.platform_courier_profiles p on p.user_id=gm.user_id
      where gm.group_id=c.group_id and gm.user_id=auth.uid()
        and p.approval_status='approved'
    ) into v_member;
  end if;

  if not (v_admin or v_supervisor or v_member) then
    raise exception 'لا تملك صلاحية الاطلاع على ترتيب هذه المجموعة' using errcode='42501';
  end if;

  return query
  with ranked as (
    select
      a.campaign_id,a.group_id,
      count(*) over() as total_count,
      row_number() over(
        order by a.score desc nulls last,
          a.completed_deliveries desc,
          a.average_response_seconds asc nulls last,
          a.average_delivery_seconds asc nulls last,
          a.created_at asc,a.courier_user_id
      ) as position,
      coalesce(
        nullif(trim(u.raw_user_meta_data->>'display_name'),''),
        nullif(trim(u.raw_user_meta_data->>'full_name'),''),
        'مندوب '||right(a.courier_user_id::text,6)
      ) as display_name,
      a.courier_user_id,
      a.completed_deliveries,a.attendance_days,a.tier,a.score,
      a.average_response_seconds,a.average_delivery_seconds,
      a.reward_egp,a.status
    from public.courier_admin_reward_awards a
    join auth.users u on u.id=a.courier_user_id
    where a.campaign_id=c.id and a.group_id=c.group_id
  )
  select
    r.campaign_id,r.group_id,(select g.name from public.courier_zone_groups g where g.id=c.group_id),r.position,r.total_count,
    case when v_admin or v_supervisor or r.courier_user_id=auth.uid()
      then r.display_name else 'مندوب ضمن مجموعتك' end,
    r.completed_deliveries,r.attendance_days,r.tier,r.score,
    r.average_response_seconds,r.average_delivery_seconds,
    case when v_admin or v_supervisor or r.courier_user_id=auth.uid()
      then r.reward_egp else null end,
    r.status,(r.courier_user_id=auth.uid())
  from ranked r
  where v_admin or v_supervisor or r.courier_user_id=auth.uid()
  order by r.position;
end;
$$;

revoke all on function public.get_courier_reward_group_leaderboard(uuid) from public,anon;
grant execute on function public.get_courier_reward_group_leaderboard(uuid) to authenticated;
comment on function public.get_courier_reward_group_leaderboard(uuid) is
  'Read-only group reward ranking. Couriers see only their own row and rank; assigned group supervisors and platform admins can see the full authorized group.';
notify pgrst,'reload schema';

-- Couriers and assigned supervisors can review completed campaign periods for their own group.
create or replace function public.get_my_courier_reward_campaigns(p_organization_id uuid default null)
returns table(
  campaign_id uuid,name text,description text,group_name text,period_type text,
  starts_at timestamptz,ends_at timestamptz,minimum_completed_deliveries integer,
  minimum_attendance_days integer,tier_rules jsonb
)
language plpgsql stable security definer set search_path=''
as $$
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول' using errcode='42501'; end if;
  return query
  select c.id,c.name,c.description,g.name,c.period_type,c.starts_at,c.ends_at,
    c.minimum_completed_deliveries,c.minimum_attendance_days,c.tier_rules
  from public.courier_admin_reward_campaigns c
  join public.courier_zone_groups g on g.id=c.group_id
  join public.courier_zone_group_members gm on gm.group_id=c.group_id and gm.user_id=auth.uid()
  where ((c.courier_source='platform' and p_organization_id is null
          and (exists(select 1 from public.platform_courier_profiles p
            where p.user_id=auth.uid() and p.approval_status='approved') or g.supervisor_user_id=auth.uid()))
      or (c.courier_source='company' and p_organization_id=c.organization_id
          and (private.is_org_member(c.organization_id) or g.supervisor_user_id=auth.uid())))
    and (c.status='active' or exists(
      select 1 from public.courier_admin_reward_awards a where a.campaign_id=c.id
    ))
  order by c.starts_at desc limit 100;
end;
$$;
revoke all on function public.get_my_courier_reward_campaigns(uuid) from public,anon;
grant execute on function public.get_my_courier_reward_campaigns(uuid) to authenticated;
notify pgrst,'reload schema';
