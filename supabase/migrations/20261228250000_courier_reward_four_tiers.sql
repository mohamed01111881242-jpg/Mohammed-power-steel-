-- Four-tier courier reward scoring: response speed, delivery speed, completed volume.
alter table public.courier_admin_reward_campaigns
  add column if not exists tier_rules jsonb not null default
  '{"weights":{"response":35,"delivery":35,"volume":30},"thresholds":[],"max_response_seconds":120,"max_delivery_seconds":1800}'::jsonb;

alter table public.courier_admin_reward_campaigns
  alter column reward_egp drop not null;
alter table public.courier_admin_reward_campaigns
  drop constraint if exists courier_admin_reward_campaigns_reward_egp_check;

alter table public.courier_admin_reward_awards
  add column if not exists tier text check (tier in ('first','second','third','fourth')),
  add column if not exists score numeric(5,2),
  add column if not exists average_response_seconds numeric(12,2),
  add column if not exists average_delivery_seconds numeric(12,2),
  add column if not exists scoring_snapshot jsonb not null default '{}'::jsonb;

create or replace function public.admin_set_courier_reward_tier_rules(p_campaign_id uuid,p_tier_rules jsonb)
returns boolean language plpgsql security definer set search_path=''
as $$
declare c public.courier_admin_reward_campaigns%rowtype;
  wr numeric; wd numeric; wv numeric; t jsonb;
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
  end if;
  select * into c from public.courier_admin_reward_campaigns where id=p_campaign_id for update;
  if c.id is null or c.status<>'active' or c.starts_at<=now()
     or exists(select 1 from public.courier_admin_reward_awards where campaign_id=c.id) then
    raise exception 'تعديل شرائح المكافأة متاح قبل بداية الفترة وقبل إنشاء نتائج';
  end if;
  if jsonb_typeof(p_tier_rules)<>'object'
     or jsonb_typeof(p_tier_rules->'weights')<>'object'
     or jsonb_typeof(p_tier_rules->'thresholds')<>'array'
     or jsonb_array_length(p_tier_rules->'thresholds')<>4 then
    raise exception 'يجب تحديد أوزان التقييم وأربع فئات بالضبط' using errcode='22023';
  end if;
  wr:=(p_tier_rules->'weights'->>'response')::numeric;
  wd:=(p_tier_rules->'weights'->>'delivery')::numeric;
  wv:=(p_tier_rules->'weights'->>'volume')::numeric;
  if wr<0 or wd<0 or wv<0 or wr+wd+wv<>100
     or coalesce((p_tier_rules->>'max_response_seconds')::integer,0)<=0
     or coalesce((p_tier_rules->>'max_delivery_seconds')::integer,0)<=0
     or coalesce((p_tier_rules->>'volume_target_deliveries')::integer,0)<1 then
    raise exception 'الأوزان يجب أن تساوي 100، وحدود السرعة أكبر من صفر' using errcode='22023';
  end if;
  if (select count(distinct x->>'tier') from jsonb_array_elements(p_tier_rules->'thresholds') x
      where x->>'tier' in ('first','second','third','fourth'))<>4 then
    raise exception 'أسماء الفئات يجب أن تكون الأولى والثانية والثالثة والرابعة' using errcode='22023';
  end if;
  if (select count(*) from jsonb_array_elements(p_tier_rules->'thresholds') x
      where (x->>'min_score')::numeric between 0 and 100
        and (x->>'reward_egp')::numeric>0)<>4 then
    raise exception 'تحقق من درجات الاستحقاق وقيم المكافآت لكل فئة' using errcode='22023';
  end if;
  if (select (x->>'min_score')::numeric from jsonb_array_elements(p_tier_rules->'thresholds') x where x->>'tier'='first')
     <= (select (x->>'min_score')::numeric from jsonb_array_elements(p_tier_rules->'thresholds') x where x->>'tier'='second')
     or (select (x->>'min_score')::numeric from jsonb_array_elements(p_tier_rules->'thresholds') x where x->>'tier'='second')
     <= (select (x->>'min_score')::numeric from jsonb_array_elements(p_tier_rules->'thresholds') x where x->>'tier'='third')
     or (select (x->>'min_score')::numeric from jsonb_array_elements(p_tier_rules->'thresholds') x where x->>'tier'='third')
     <= (select (x->>'min_score')::numeric from jsonb_array_elements(p_tier_rules->'thresholds') x where x->>'tier'='fourth') then
    raise exception 'درجات الفئات يجب أن تكون تنازلية من الأولى إلى الرابعة' using errcode='22023';
  end if;
  update public.courier_admin_reward_campaigns set tier_rules=p_tier_rules,
    terms_snapshot=terms_snapshot||jsonb_build_object('tier_rules',p_tier_rules)
  where id=c.id;
  return true;
end;
$$;

create or replace function public.admin_generate_courier_reward_awards(p_campaign_id uuid)
returns integer language plpgsql security definer set search_path=''
as $$
declare
  c public.courier_admin_reward_campaigns%rowtype;
  m record;
  v_deliveries integer;
  v_max_group_deliveries integer;
  v_attendance integer;
  v_avg_response numeric;
  v_avg_delivery numeric;
  v_response_score numeric;
  v_delivery_score numeric;
  v_volume_score numeric;
  v_score numeric;
  v_tier text;
  v_reward numeric;
  v_added integer:=0;
  v_max_response numeric;
  v_max_delivery numeric;
  v_wr numeric; v_wd numeric; v_wv numeric;
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
  end if;
  select * into c from public.courier_admin_reward_campaigns where id=p_campaign_id for update;
  if c.id is null or c.status not in ('active','closed') then
    raise exception 'فترة المكافأة غير متاحة للتقييم';
  end if;
  if c.ends_at>now() then
    raise exception 'لا يمكن تقييم المكافأة قبل انتهاء الفترة المحددة' using errcode='22023';
  end if;
  if jsonb_array_length(c.tier_rules->'thresholds')<>4 then
    raise exception 'يجب على الإدارة تحديد مكافآت الفئات الأربع قبل احتساب النتائج' using errcode='22023';
  end if;
  v_max_response:=(c.tier_rules->>'max_response_seconds')::numeric;
  v_max_delivery:=(c.tier_rules->>'max_delivery_seconds')::numeric;
  v_wr:=(c.tier_rules->'weights'->>'response')::numeric;
  v_wd:=(c.tier_rules->'weights'->>'delivery')::numeric;
  v_wv:=(c.tier_rules->'weights'->>'volume')::numeric;

  -- Volume is ranked against the highest completed-order count in this same group and period.
  if c.courier_source='company' then
    select coalesce(max(q.total),0)::integer into v_max_group_deliveries
    from (
      select count(*)::integer as total
      from public.courier_zone_group_members gm
      join public.delivery_courier_assignments a on a.courier_user_id=gm.user_id
      where gm.group_id=c.group_id and a.provider_organization_id=c.organization_id
        and a.status='delivered' and a.delivered_at>=c.starts_at and a.delivered_at<=c.ends_at
      group by gm.user_id
    ) q;
  else
    select coalesce(max(q.total),0)::integer into v_max_group_deliveries
    from (
      select count(*)::integer as total
      from public.courier_zone_group_members gm
      join public.platform_delivery_assignments a on a.courier_user_id=gm.user_id
      where gm.group_id=c.group_id
        and a.status='delivered' and a.delivered_at>=c.starts_at and a.delivered_at<=c.ends_at
      group by gm.user_id
    ) q;
  end if;

  for m in
    select gm.user_id
    from public.courier_zone_group_members gm
    where gm.group_id=c.group_id
      and ((c.courier_source='platform' and exists(
          select 1 from public.platform_courier_profiles p
          where p.user_id=gm.user_id and p.approval_status='approved'))
        or (c.courier_source='company' and exists(
          select 1 from public.memberships ms
          where ms.organization_id=c.organization_id and ms.user_id=gm.user_id and ms.member_role='staff')))
    order by gm.user_id
  loop
    if c.courier_source='company' then
      select count(*)::integer into v_deliveries
      from public.delivery_courier_assignments a
      where a.provider_organization_id=c.organization_id and a.courier_user_id=m.user_id
        and a.status='delivered' and a.delivered_at>=c.starts_at and a.delivered_at<=c.ends_at;
      select avg(extract(epoch from (a.responded_at-a.offered_at))),
             avg(extract(epoch from (a.delivered_at-a.picked_up_at)))
        into v_avg_response,v_avg_delivery
      from public.delivery_courier_assignments a
      where a.provider_organization_id=c.organization_id and a.courier_user_id=m.user_id
        and a.offered_at>=c.starts_at and a.offered_at<=c.ends_at
        and a.responded_at is not null and a.responded_at>=a.offered_at
        and (a.delivered_at is null or a.picked_up_at is null or a.delivered_at>=a.picked_up_at);
    else
      select count(*)::integer into v_deliveries
      from public.platform_delivery_assignments a
      where a.courier_user_id=m.user_id and a.status='delivered'
        and a.delivered_at>=c.starts_at and a.delivered_at<=c.ends_at;
      select avg(extract(epoch from (a.responded_at-a.offered_at))),
             avg(extract(epoch from (a.delivered_at-a.picked_up_at)))
        into v_avg_response,v_avg_delivery
      from public.platform_delivery_assignments a
      where a.courier_user_id=m.user_id
        and a.offered_at>=c.starts_at and a.offered_at<=c.ends_at
        and a.responded_at is not null and a.responded_at>=a.offered_at
        and (a.delivered_at is null or a.picked_up_at is null or a.delivered_at>=a.picked_up_at);
    end if;

    select count(distinct a.work_date)::integer into v_attendance
    from public.courier_start_attendance a
    join public.courier_start_assignments s on s.id=a.assignment_id
    where a.user_id=m.user_id and s.courier_source=c.courier_source
      and s.organization_id is not distinct from c.organization_id
      and a.work_date between c.starts_at::date and c.ends_at::date
      and a.status in ('present','late');

    if v_deliveries>=c.minimum_completed_deliveries and v_attendance>=c.minimum_attendance_days
       and v_avg_response is not null and v_avg_delivery is not null then
      v_response_score:=greatest(0,least(100,100*(1-v_avg_response/v_max_response)));
      v_delivery_score:=greatest(0,least(100,100*(1-v_avg_delivery/v_max_delivery)));
      v_volume_score:=greatest(0,least(100,100*v_deliveries/greatest(1,v_max_group_deliveries)));
      v_score:=round((v_response_score*v_wr+v_delivery_score*v_wd+v_volume_score*v_wv)/100,2);

      select x->>'tier',(x->>'reward_egp')::numeric into v_tier,v_reward
      from jsonb_array_elements(c.tier_rules->'thresholds') x
      where v_score >= (x->>'min_score')::numeric and (x->>'reward_egp')::numeric>0
      order by (x->>'min_score')::numeric desc limit 1;

      if v_tier is not null then
        insert into public.courier_admin_reward_awards(
          campaign_id,group_id,courier_source,organization_id,courier_user_id,
          completed_deliveries,attendance_days,reward_egp,tier,score,
          average_response_seconds,average_delivery_seconds,scoring_snapshot
        ) values (
          c.id,c.group_id,c.courier_source,c.organization_id,m.user_id,
          v_deliveries,v_attendance,v_reward,v_tier,v_score,
          round(v_avg_response,2),round(v_avg_delivery,2),
          jsonb_build_object('response_score',round(v_response_score,2),
            'delivery_score',round(v_delivery_score,2),'volume_score',round(v_volume_score,2),
            'weights',c.tier_rules->'weights','thresholds',c.tier_rules->'thresholds',
            'max_response_seconds',v_max_response,'max_delivery_seconds',v_max_delivery,
            'volume_target_deliveries',c.tier_rules->'volume_target_deliveries')
        ) on conflict(campaign_id,courier_user_id) do nothing;
        if found then
          v_added:=v_added+1;
          perform private.queue_maaref_notification(
            m.user_id,'courier_admin_reward_pending:'||c.id::text||':'||m.user_id::text,
            'delivery','نتيجة فئتك في مكافأة معارف',
            'وصل تقييمك إلى الفئة '||
              case v_tier when 'first' then 'الأولى' when 'second' then 'الثانية'
                when 'third' then 'الثالثة' else 'الرابعة' end||
              ' بمكافأة مقترحة '||to_char(v_reward,'FM999999990.00')||
              ' جنيه. النتيجة قيد اعتماد الإدارة.',
            'courier.html#courier-campaigns',
            jsonb_build_object('campaign_id',c.id,'tier',v_tier,'score',v_score,
              'reward_egp',v_reward,'status','pending_review')
          );
        end if;
      end if;
    end if;
    v_tier:=null; v_reward:=null;
  end loop;
  return v_added;
end;
$$;

drop function if exists public.admin_list_courier_reward_awards(uuid);
create function public.admin_list_courier_reward_awards(p_campaign_id uuid)
returns table(
  award_id uuid,courier_user_id uuid,courier_name text,courier_source text,
  completed_deliveries integer,attendance_days integer,tier text,score numeric,
  average_response_seconds numeric,average_delivery_seconds numeric,
  reward_egp numeric,status text,created_at timestamptz
)
language plpgsql stable security definer set search_path=''
as $$
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
  end if;
  return query
  select a.id,a.courier_user_id,
    coalesce(nullif(trim(u.raw_user_meta_data->>'display_name'),''),nullif(trim(u.raw_user_meta_data->>'full_name'),''),'مندوب '||right(a.courier_user_id::text,6)),
    a.courier_source,a.completed_deliveries,a.attendance_days,a.tier,a.score,
    a.average_response_seconds,a.average_delivery_seconds,a.reward_egp,a.status,a.created_at
  from public.courier_admin_reward_awards a
  join auth.users u on u.id=a.courier_user_id
  where a.campaign_id=p_campaign_id order by a.score desc nulls last,a.created_at desc;
end;
$$;

revoke all on function public.admin_set_courier_reward_tier_rules(uuid,jsonb) from public,anon;
grant execute on function public.admin_set_courier_reward_tier_rules(uuid,jsonb) to authenticated;
revoke all on function public.admin_generate_courier_reward_awards(uuid) from public,anon;
grant execute on function public.admin_generate_courier_reward_awards(uuid) to authenticated;
revoke all on function public.admin_list_courier_reward_awards(uuid) from public,anon;
grant execute on function public.admin_list_courier_reward_awards(uuid) to authenticated;
comment on column public.courier_admin_reward_campaigns.tier_rules is
  'Four admin-configured reward tiers scored by response speed, delivery speed and completed delivery volume; no fixed amounts are enabled until admin configuration.';
notify pgrst,'reload schema';

-- Base campaign amount is intentionally optional: actual amounts come only from the four admin-configured tiers.
create or replace function public.admin_create_courier_reward_campaign(
  p_group_id uuid,p_name text,p_description text,p_period_type text,
  p_starts_at timestamptz,p_ends_at timestamptz,
  p_minimum_completed_deliveries integer,p_minimum_attendance_days integer,
  p_reward_egp numeric default null
)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_group public.courier_zone_groups%rowtype; v_id uuid;
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
  end if;
  select * into v_group from public.courier_zone_groups where id=p_group_id and is_active for share;
  if v_group.id is null then raise exception 'مجموعة المندوبين غير موجودة أو غير نشطة'; end if;
  if nullif(trim(p_name),'') is null or length(trim(p_name))>140
     or p_period_type not in ('weekly','monthly','custom')
     or p_starts_at is null or p_ends_at is null or p_ends_at<=p_starts_at
     or p_minimum_completed_deliveries is null or p_minimum_completed_deliveries<1
     or p_minimum_attendance_days is null or p_minimum_attendance_days<0
     or p_minimum_attendance_days>greatest(1,(p_ends_at::date-p_starts_at::date)+1)
     or (p_reward_egp is not null and p_reward_egp<=0) then
    raise exception 'بيانات فترة المكافأة أو شروطها غير صحيحة' using errcode='22023';
  end if;
  insert into public.courier_admin_reward_campaigns(
    group_id,courier_source,organization_id,name,description,period_type,starts_at,ends_at,
    minimum_completed_deliveries,minimum_attendance_days,reward_egp,terms_snapshot,created_by
  ) values (
    v_group.id,v_group.courier_source,v_group.organization_id,trim(p_name),coalesce(p_description,''),
    p_period_type,p_starts_at,p_ends_at,p_minimum_completed_deliveries,p_minimum_attendance_days,
    p_reward_egp,jsonb_build_object('period_type',p_period_type,'starts_at',p_starts_at,
      'ends_at',p_ends_at,'minimum_completed_deliveries',p_minimum_completed_deliveries,
      'minimum_attendance_days',p_minimum_attendance_days,'group_id',v_group.id,'group_name',v_group.name),
    auth.uid()
  ) returning id into v_id;
  return v_id;
end;
$$;
revoke all on function public.admin_create_courier_reward_campaign(uuid,text,text,text,timestamptz,timestamptz,integer,integer,numeric) from public,anon;
grant execute on function public.admin_create_courier_reward_campaign(uuid,text,text,text,timestamptz,timestamptz,integer,integer,numeric) to authenticated;
notify pgrst,'reload schema';

drop function if exists public.get_my_courier_admin_rewards(uuid);
create function public.get_my_courier_admin_rewards(p_organization_id uuid default null)
returns table(
  award_id uuid,campaign_name text,group_name text,period_type text,
  starts_at timestamptz,ends_at timestamptz,reward_egp numeric,status text,
  completed_deliveries integer,attendance_days integer,created_at timestamptz,
  tier text,score numeric,average_response_seconds numeric,average_delivery_seconds numeric
)
language plpgsql stable security definer set search_path=''
as $$
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول' using errcode='42501'; end if;
  return query
  select a.id,c.name,g.name,c.period_type,c.starts_at,c.ends_at,a.reward_egp,a.status,
    a.completed_deliveries,a.attendance_days,a.created_at,a.tier,a.score,
    a.average_response_seconds,a.average_delivery_seconds
  from public.courier_admin_reward_awards a
  join public.courier_admin_reward_campaigns c on c.id=a.campaign_id
  join public.courier_zone_groups g on g.id=a.group_id
  where a.courier_user_id=auth.uid()
    and ((a.courier_source='platform' and p_organization_id is null
          and exists(select 1 from public.platform_courier_profiles p where p.user_id=auth.uid()))
      or (a.courier_source='company' and p_organization_id=a.organization_id
          and private.is_org_member(a.organization_id)))
  order by a.created_at desc
  limit 100;
end;
$$;
revoke all on function public.get_my_courier_admin_rewards(uuid) from public,anon;
grant execute on function public.get_my_courier_admin_rewards(uuid) to authenticated;
notify pgrst,'reload schema';

-- Re-run isolated CI with the shell-safe reward notification fixture.

-- CI fixture now avoids shell expansion of PostgreSQL function bodies.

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
  where c.status='active' and c.ends_at>=now()
    and ((c.courier_source='platform' and p_organization_id is null
          and exists(select 1 from public.platform_courier_profiles p
            where p.user_id=auth.uid() and p.approval_status='approved'))
      or (c.courier_source='company' and p_organization_id=c.organization_id
          and private.is_org_member(c.organization_id)))
  order by c.starts_at asc limit 50;
end;
$$;
revoke all on function public.get_my_courier_reward_campaigns(uuid) from public,anon;
grant execute on function public.get_my_courier_reward_campaigns(uuid) to authenticated;
notify pgrst,'reload schema';

create or replace function public.admin_create_courier_reward_campaign_with_tiers(
  p_group_id uuid,p_name text,p_description text,p_period_type text,
  p_starts_at timestamptz,p_ends_at timestamptz,
  p_minimum_completed_deliveries integer,p_minimum_attendance_days integer,
  p_tier_rules jsonb
)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_campaign_id uuid; v_campaign public.courier_admin_reward_campaigns%rowtype; v_member record;
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
  end if;
  v_campaign_id:=public.admin_create_courier_reward_campaign(
    p_group_id,p_name,p_description,p_period_type,p_starts_at,p_ends_at,
    p_minimum_completed_deliveries,p_minimum_attendance_days,null
  );
  perform public.admin_set_courier_reward_tier_rules(v_campaign_id,p_tier_rules);
  select * into v_campaign from public.courier_admin_reward_campaigns where id=v_campaign_id;
  for v_member in select user_id from public.courier_zone_group_members where group_id=p_group_id loop
    perform private.queue_maaref_notification(
      v_member.user_id,'courier_reward_campaign:'||v_campaign_id::text||':'||v_member.user_id::text,
      'delivery','إدارة معارف أعلنت مسابقة مكافآت جديدة',
      'تم فتح فترة مكافآت "'||v_campaign.name||'" لمجموعتك. راجع الفئات الأربع وشروط الأداء ومواعيد الفترة من قسم الأهداف والحوافز في تطبيق المندوب.',
      'courier.html#courier-campaigns',
      jsonb_build_object('campaign_id',v_campaign_id,'group_id',p_group_id,
        'starts_at',v_campaign.starts_at,'ends_at',v_campaign.ends_at)
    );
  end loop;
  return v_campaign_id;
end;
$$;
revoke all on function public.admin_create_courier_reward_campaign_with_tiers(uuid,text,text,text,timestamptz,timestamptz,integer,integer,jsonb) from public,anon;
grant execute on function public.admin_create_courier_reward_campaign_with_tiers(uuid,text,text,text,timestamptz,timestamptz,integer,integer,jsonb) to authenticated;
notify pgrst,'reload schema';
