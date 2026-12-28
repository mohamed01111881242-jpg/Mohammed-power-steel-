-- Platform-admin controlled, group-scoped courier reward campaigns.
-- Awards are calculated only after the configured period closes and are credited
-- to the existing courier wallet only after an explicit admin approval.

create table if not exists public.courier_admin_reward_campaigns (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references public.courier_zone_groups(id) on delete restrict,
  courier_source text not null check (courier_source in ('company','platform')),
  organization_id uuid references public.organizations(id) on delete restrict,
  name text not null check (length(trim(name)) between 2 and 140),
  description text not null default '',
  period_type text not null check (period_type in ('weekly','monthly','custom')),
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  minimum_completed_deliveries integer not null default 0 check (minimum_completed_deliveries >= 0),
  minimum_attendance_days integer not null default 0 check (minimum_attendance_days >= 0),
  reward_egp numeric(12,2) not null check (reward_egp > 0),
  status text not null default 'active' check (status in ('active','paused','closed','cancelled')),
  terms_snapshot jsonb not null default '{}'::jsonb,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  check (ends_at > starts_at),
  check ((courier_source='platform' and organization_id is null) or (courier_source='company' and organization_id is not null))
);
create index if not exists courier_admin_reward_campaign_period_idx
  on public.courier_admin_reward_campaigns(status,ends_at desc,group_id);

create table if not exists public.courier_admin_reward_awards (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null references public.courier_admin_reward_campaigns(id) on delete restrict,
  group_id uuid not null references public.courier_zone_groups(id) on delete restrict,
  courier_source text not null check (courier_source in ('company','platform')),
  organization_id uuid references public.organizations(id) on delete restrict,
  courier_user_id uuid not null references auth.users(id) on delete restrict,
  completed_deliveries integer not null default 0 check (completed_deliveries >= 0),
  attendance_days integer not null default 0 check (attendance_days >= 0),
  reward_egp numeric(12,2) not null check (reward_egp > 0),
  status text not null default 'pending_review' check (status in ('pending_review','approved','reversed')),
  created_at timestamptz not null default now(),
  approved_by uuid references auth.users(id),
  approved_at timestamptz,
  unique(campaign_id,courier_user_id),
  check ((courier_source='platform' and organization_id is null) or (courier_source='company' and organization_id is not null))
);
create index if not exists courier_admin_reward_awards_courier_idx
  on public.courier_admin_reward_awards(courier_user_id,created_at desc);

alter table public.courier_admin_reward_campaigns enable row level security;
alter table public.courier_admin_reward_awards enable row level security;
revoke all on public.courier_admin_reward_campaigns from public,anon,authenticated;
revoke all on public.courier_admin_reward_awards from public,anon,authenticated;

-- A unique wallet reference makes a platform-courier reward credit idempotent.
alter table public.platform_courier_wallet_ledger
  add column if not exists reward_award_id uuid
  references public.courier_admin_reward_awards(id) on delete restrict;
create unique index if not exists platform_courier_wallet_reward_once_idx
  on public.platform_courier_wallet_ledger(reward_award_id)
  where reward_award_id is not null;

create or replace function public.admin_list_courier_reward_groups()
returns table(group_id uuid,group_name text,courier_source text,organization_id uuid,organization_name text,member_count bigint)
language plpgsql stable security definer set search_path=''
as $$
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
  end if;
  return query
  select g.id,g.name,g.courier_source,g.organization_id,o.name,
    count(m.user_id)
  from public.courier_zone_groups g
  left join public.organizations o on o.id=g.organization_id
  left join public.courier_zone_group_members m on m.group_id=g.id
  where g.is_active
  group by g.id,g.name,g.courier_source,g.organization_id,o.name
  order by g.name;
end;
$$;

create or replace function public.admin_create_courier_reward_campaign(
  p_group_id uuid,
  p_name text,
  p_description text,
  p_period_type text,
  p_starts_at timestamptz,
  p_ends_at timestamptz,
  p_minimum_completed_deliveries integer,
  p_minimum_attendance_days integer,
  p_reward_egp numeric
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
     or p_minimum_completed_deliveries is null or p_minimum_completed_deliveries<0
     or p_minimum_attendance_days is null or p_minimum_attendance_days<0
     or p_minimum_attendance_days>greatest(1,(p_ends_at::date-p_starts_at::date)+1)
     or p_reward_egp is null or p_reward_egp<=0 then
    raise exception 'بيانات فترة المكافأة أو شروطها غير صحيحة' using errcode='22023';
  end if;
  insert into public.courier_admin_reward_campaigns(
    group_id,courier_source,organization_id,name,description,period_type,starts_at,ends_at,
    minimum_completed_deliveries,minimum_attendance_days,reward_egp,terms_snapshot,created_by
  ) values (
    v_group.id,v_group.courier_source,v_group.organization_id,trim(p_name),coalesce(p_description,''),
    p_period_type,p_starts_at,p_ends_at,p_minimum_completed_deliveries,p_minimum_attendance_days,
    p_reward_egp,
    jsonb_build_object('period_type',p_period_type,'starts_at',p_starts_at,'ends_at',p_ends_at,
      'minimum_completed_deliveries',p_minimum_completed_deliveries,
      'minimum_attendance_days',p_minimum_attendance_days,'reward_egp',p_reward_egp,
      'group_id',v_group.id,'group_name',v_group.name),
    auth.uid()
  ) returning id into v_id;
  return v_id;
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
  v_added integer:=0;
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

  for m in
    select gm.user_id
    from public.courier_zone_group_members gm
    where gm.group_id=c.group_id
      and (
        (c.courier_source='platform' and exists(
          select 1 from public.platform_courier_profiles p
          where p.user_id=gm.user_id and p.approval_status='approved'
        ))
        or
        (c.courier_source='company' and exists(
          select 1 from public.memberships ms
          where ms.organization_id=c.organization_id and ms.user_id=gm.user_id and ms.member_role='staff'
        ))
      )
    order by gm.user_id
  loop
    if c.courier_source='company' then
      select count(*)::integer into v_deliveries
      from public.delivery_courier_assignments a
      where a.provider_organization_id=c.organization_id and a.courier_user_id=m.user_id
        and a.status='delivered' and a.delivered_at>=c.starts_at and a.delivered_at<=c.ends_at;
    else
      select count(*)::integer into v_deliveries
      from public.platform_delivery_assignments a
      where a.courier_user_id=m.user_id and a.status='delivered'
        and a.delivered_at>=c.starts_at and a.delivered_at<=c.ends_at;
    end if;

    select count(distinct a.work_date)::integer into v_attendance
    from public.courier_start_attendance a
    join public.courier_start_assignments s on s.id=a.assignment_id
    where a.user_id=m.user_id
      and s.courier_source=c.courier_source
      and s.organization_id is not distinct from c.organization_id
      and a.work_date between c.starts_at::date and c.ends_at::date
      and a.status in ('present','late');

    if v_deliveries>=c.minimum_completed_deliveries and v_attendance>=c.minimum_attendance_days then
      insert into public.courier_admin_reward_awards(
        campaign_id,group_id,courier_source,organization_id,courier_user_id,
        completed_deliveries,attendance_days,reward_egp
      ) values (
        c.id,c.group_id,c.courier_source,c.organization_id,m.user_id,
        v_deliveries,v_attendance,c.reward_egp
      ) on conflict(campaign_id,courier_user_id) do nothing;
      if found then
        v_added:=v_added+1;
        perform private.queue_maaref_notification(
          m.user_id,
          'courier_admin_reward_pending:'||c.id::text||':'||m.user_id::text,
          'delivery',
          'تم ترشيحك لمكافأة من معارف',
          'حققت شروط مكافأة '||c.name||'. المكافأة قيد مراجعة الإدارة قبل إضافتها لمحفظتك.',
          'courier.html#rewards',
          jsonb_build_object('campaign_id',c.id,'group_id',c.group_id,'reward_egp',c.reward_egp,'status','pending_review')
        );
      end if;
    end if;
  end loop;
  return v_added;
end;
$$;

create or replace function public.admin_list_courier_reward_campaigns()
returns table(
  campaign_id uuid,group_id uuid,group_name text,courier_source text,period_type text,
  name text,description text,starts_at timestamptz,ends_at timestamptz,
  minimum_completed_deliveries integer,minimum_attendance_days integer,
  reward_egp numeric,status text,award_count bigint,pending_count bigint,approved_count bigint
)
language plpgsql stable security definer set search_path=''
as $$
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
  end if;
  return query
  select c.id,c.group_id,g.name,c.courier_source,c.period_type,c.name,c.description,
    c.starts_at,c.ends_at,c.minimum_completed_deliveries,c.minimum_attendance_days,
    c.reward_egp,c.status,count(a.id),
    count(a.id) filter(where a.status='pending_review'),
    count(a.id) filter(where a.status='approved')
  from public.courier_admin_reward_campaigns c
  join public.courier_zone_groups g on g.id=c.group_id
  left join public.courier_admin_reward_awards a on a.campaign_id=c.id
  group by c.id,g.name
  order by c.created_at desc
  limit 200;
end;
$$;

create or replace function public.admin_list_courier_reward_awards(p_campaign_id uuid)
returns table(
  award_id uuid,courier_user_id uuid,courier_name text,courier_source text,
  completed_deliveries integer,attendance_days integer,reward_egp numeric,
  status text,created_at timestamptz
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
    a.courier_source,a.completed_deliveries,a.attendance_days,a.reward_egp,a.status,a.created_at
  from public.courier_admin_reward_awards a
  join auth.users u on u.id=a.courier_user_id
  where a.campaign_id=p_campaign_id
  order by a.created_at desc;
end;
$$;

create or replace function public.admin_review_courier_reward_award(p_award_id uuid,p_decision text)
returns boolean language plpgsql security definer set search_path=''
as $$
declare a public.courier_admin_reward_awards%rowtype; c public.courier_admin_reward_campaigns%rowtype;
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
  end if;
  select * into a from public.courier_admin_reward_awards where id=p_award_id for update;
  if a.id is null then raise exception 'المكافأة غير موجودة'; end if;
  select * into c from public.courier_admin_reward_campaigns where id=a.campaign_id;
  if p_decision='approve' then
    if a.status<>'pending_review' then raise exception 'المكافأة ليست قيد المراجعة'; end if;
    if a.courier_source='company' then
      insert into public.courier_wallet_ledger(
        organization_id,courier_user_id,entry_type,amount_egp,status,description,
        idempotency_key,created_by,reviewed_by,reviewed_at
      ) values (
        a.organization_id,a.courier_user_id,'bonus',a.reward_egp,'posted',
        'مكافأة إدارية: '||c.name,'admin-reward:'||a.id::text,auth.uid(),auth.uid(),now()
      ) on conflict(organization_id,idempotency_key) do nothing;
    else
      insert into public.platform_courier_wallet_ledger(
        courier_user_id,entry_type,amount_egp,status,description,reward_award_id
      ) values (
        a.courier_user_id,'bonus',a.reward_egp,'approved',
        'مكافأة إدارية: '||c.name,a.id
      ) on conflict(reward_award_id) where reward_award_id is not null do nothing;
    end if;
    update public.courier_admin_reward_awards
      set status='approved',approved_by=auth.uid(),approved_at=now()
      where id=a.id;
    perform private.queue_maaref_notification(
      a.courier_user_id,
      'courier_admin_reward_approved:'||a.id::text,
      'delivery',
      'تم اعتماد مكافأتك',
      'تم اعتماد مكافأة '||c.name||' بقيمة '||to_char(a.reward_egp,'FM999999990.00')||' جنيه وإضافتها إلى محفظتك.',
      'courier.html#rewards',
      jsonb_build_object('award_id',a.id,'campaign_id',c.id,'reward_egp',a.reward_egp,'status','approved')
    );
  elsif p_decision='reverse' then
    if a.status<>'approved' then raise exception 'لا يمكن عكس مكافأة غير معتمدة'; end if;
    if a.courier_source='company' then
      update public.courier_wallet_ledger set status='reversed',reviewed_by=auth.uid(),reviewed_at=now()
      where organization_id=a.organization_id and idempotency_key='admin-reward:'||a.id::text and status='posted';
    else
      update public.platform_courier_wallet_ledger set status='reversed'
      where reward_award_id=a.id and status='approved';
    end if;
    update public.courier_admin_reward_awards set status='reversed' where id=a.id;
  else
    raise exception 'قرار مراجعة المكافأة غير صالح' using errcode='22023';
  end if;
  return true;
end;
$$;

create or replace function public.get_my_courier_admin_rewards(p_organization_id uuid default null)
returns table(
  award_id uuid,campaign_name text,group_name text,period_type text,
  starts_at timestamptz,ends_at timestamptz,reward_egp numeric,status text,
  completed_deliveries integer,attendance_days integer,created_at timestamptz
)
language plpgsql stable security definer set search_path=''
as $$
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول' using errcode='42501'; end if;
  return query
  select a.id,c.name,g.name,c.period_type,c.starts_at,c.ends_at,a.reward_egp,a.status,
    a.completed_deliveries,a.attendance_days,a.created_at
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

revoke all on function public.admin_list_courier_reward_groups() from public,anon;
revoke all on function public.admin_create_courier_reward_campaign(uuid,text,text,text,timestamptz,timestamptz,integer,integer,numeric) from public,anon;
revoke all on function public.admin_generate_courier_reward_awards(uuid) from public,anon;
revoke all on function public.admin_list_courier_reward_campaigns() from public,anon;
revoke all on function public.admin_list_courier_reward_awards(uuid) from public,anon;
revoke all on function public.admin_review_courier_reward_award(uuid,text) from public,anon;
revoke all on function public.get_my_courier_admin_rewards(uuid) from public,anon;
grant execute on function public.admin_list_courier_reward_groups() to authenticated;
grant execute on function public.admin_create_courier_reward_campaign(uuid,text,text,text,timestamptz,timestamptz,integer,integer,numeric) to authenticated;
grant execute on function public.admin_generate_courier_reward_awards(uuid) to authenticated;
grant execute on function public.admin_list_courier_reward_campaigns() to authenticated;
grant execute on function public.admin_list_courier_reward_awards(uuid) to authenticated;
grant execute on function public.admin_review_courier_reward_award(uuid,text) to authenticated;
grant execute on function public.get_my_courier_admin_rewards(uuid) to authenticated;

comment on table public.courier_admin_reward_campaigns is
  'Platform-admin reward campaigns scoped to an existing courier group and an explicit weekly, monthly, or custom period. Amounts are configured by administration; no financial credit occurs before award approval.';
comment on table public.courier_admin_reward_awards is
  'Per-courier reward eligibility snapshots and approval status. Unique campaign/courier key prevents duplicate awards.';
notify pgrst,'reload schema';
