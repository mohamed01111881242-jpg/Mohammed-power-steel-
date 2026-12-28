-- Four-tier courier reward scoring: response speed, delivery speed, completed volume.
alter table public.courier_admin_reward_campaigns
  add column if not exists tier_rules jsonb not null default
  '{"weights":{"response":35,"delivery":35,"volume":30},"thresholds":[{"tier":"first","min_score":90,"reward_egp":100},{"tier":"second","min_score":80,"reward_egp":70},{"tier":"third","min_score":70,"reward_egp":40},{"tier":"fourth","min_score":60,"reward_egp":20}],"max_response_seconds":120,"max_delivery_seconds":1800}'::jsonb;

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
     or coalesce((p_tier_rules->>'max_delivery_seconds')::integer,0)<=0 then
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
     < (select (x->>'min_score')::numeric from jsonb_array_elements(p_tier_rules->'thresholds') x where x->>'tier'='second')
     or (select (x->>'min_score')::numeric from jsonb_array_elements(p_tier_rules->'thresholds') x where x->>'tier'='second')
     < (select (x->>'min_score')::numeric from jsonb_array_elements(p_tier_rules->'thresholds') x where x->>'tier'='third')
     or (select (x->>'min_score')::numeric from jsonb_array_elements(p_tier_rules->'thresholds') x where x->>'tier'='third')
     < (select (x->>'min_score')::numeric from jsonb_array_elements(p_tier_rules->'thresholds') x where x->>'tier'='fourth') then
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
  v_max_response:=(c.tier_rules->>'max_response_seconds')::numeric;
  v_max_delivery:=(c.tier_rules->>'max_delivery_seconds')::numeric;
  v_wr:=(c.tier_rules->'weights'->>'response')::numeric;
  v_wd:=(c.tier_rules->'weights'->>'delivery')::numeric;
  v_wv:=(c.tier_rules->'weights'->>'volume')::numeric;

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
      v_volume_score:=greatest(0,least(100,100*v_deliveries/greatest(1,c.minimum_completed_deliveries)));
      v_score:=round((v_response_score*v_wr+v_delivery_score*v_wd+v_volume_score*v_wv)/100,2);

      select x->>'tier',(x->>'reward_egp')::numeric into v_tier,v_reward
      from jsonb_array_elements(c.tier_rules->'thresholds') x
      where v_score >= (x->>'min_score')::numeric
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
            'max_response_seconds',v_max_response,'max_delivery_seconds',v_max_delivery)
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
            'courier.html#rewards',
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

create or replace function public.admin_list_courier_reward_awards(p_campaign_id uuid)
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
