-- First 30 days are fully unlocked for every new organization.
-- After the trial, access automatically falls back to the existing basic free plan.
insert into public.subscription_plans
  (code, name, description, price_egp, billing_period_days, features, is_free, is_active, display_order)
values
  ('first_month_full_trial', 'الشهر الأول مجانًا — كل المميزات',
   'تجربة مجانية لمدة 30 يومًا مع فتح جميع مميزات المنصة وحدود استخدام غير مقيدة',
   0, 30,
   '{"all_features":true,"monthly_requests":2147483647,"monthly_offers":2147483647,"team_members":2147483647,"featured_listing":true,"advanced_reports":true,"ai_assistant":true,"smart_negotiation":true,"delivery_management":true,"restaurant_tools":true,"analytics":true,"whatsapp_channels":true,"priority_support":true}'::jsonb,
   true, true, 99)
on conflict (code) do update set
  name = excluded.name,
  description = excluded.description,
  price_egp = excluded.price_egp,
  billing_period_days = excluded.billing_period_days,
  features = excluded.features,
  is_free = excluded.is_free,
  is_active = excluded.is_active,
  display_order = excluded.display_order,
  updated_at = now();

-- Automatically start the trial when any organization/account type is created.
create or replace function private.assign_first_month_full_trial()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_plan_id uuid;
  v_now timestamptz := now();
begin
  select id into v_plan_id
  from public.subscription_plans
  where code = 'first_month_full_trial';

  if v_plan_id is null then
    raise exception 'Full-feature trial plan is missing';
  end if;

  update public.organizations
  set trial_started_at = v_now
  where id = new.id and trial_started_at is null;

  insert into public.subscriptions (
    organization_id, plan_id, status, started_at,
    current_period_start, current_period_end, grace_until,
    trial_started_at, trial_ends_at, auto_renew
  ) values (
    new.id, v_plan_id, 'trialing', v_now,
    v_now, v_now + interval '30 days', v_now + interval '37 days',
    v_now, v_now + interval '30 days', false
  )
  on conflict (organization_id) do nothing;

  return new;
end;
$$;

revoke all on function private.assign_first_month_full_trial() from public, anon, authenticated;

drop trigger if exists organizations_start_full_trial on public.organizations;
create trigger organizations_start_full_trial
after insert on public.organizations
for each row execute function private.assign_first_month_full_trial();

-- Existing organizations at launch also receive the first full month once.
do $$
declare
  v_plan_id uuid;
  v_now timestamptz := now();
begin
  select id into v_plan_id
  from public.subscription_plans
  where code = 'first_month_full_trial';

  insert into public.subscriptions (
    organization_id, plan_id, status, started_at,
    current_period_start, current_period_end, grace_until,
    trial_started_at, trial_ends_at, auto_renew
  )
  select o.id, v_plan_id, 'trialing', v_now,
         v_now, v_now + interval '30 days', v_now + interval '37 days',
         v_now, v_now + interval '30 days', false
  from public.organizations o
  where not exists (
    select 1 from public.subscriptions s where s.organization_id = o.id
  )
  on conflict (organization_id) do nothing;

  update public.organizations o
  set trial_started_at = coalesce(o.trial_started_at, s.trial_started_at)
  from public.subscriptions s
  where s.organization_id = o.id
    and s.status = 'trialing'
    and s.plan_id = v_plan_id
    and o.trial_started_at is null;
end;
$$;

-- Trial expiry is immediate; the 7-day grace period remains for paid subscriptions only.
create or replace function public.get_organization_subscription_access(p_organization_id uuid)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_sub public.subscriptions%rowtype;
  v_plan public.subscription_plans%rowtype;
  v_access text;
  v_access_until timestamptz;
begin
  if (select auth.uid()) is null or not private.is_org_member(p_organization_id) then
    raise exception 'Not authorized to inspect this organization subscription';
  end if;

  select * into v_sub
  from public.subscriptions
  where organization_id = p_organization_id;

  if not found then
    select * into v_plan
    from public.subscription_plans
    where code = 'free' and is_active = true;

    return jsonb_build_object(
      'status','free','plan_code',v_plan.code,'plan_name',v_plan.name,
      'features',v_plan.features,'access_until',null,'days_remaining',null
    );
  end if;

  select * into v_plan
  from public.subscription_plans
  where id = v_sub.plan_id;

  if v_sub.status = 'trialing' then
    if now() <= coalesce(v_sub.trial_ends_at, v_sub.current_period_end) then
      v_access := 'trialing';
      v_access_until := coalesce(v_sub.trial_ends_at, v_sub.current_period_end);
    else
      v_access := 'expired';
      v_access_until := coalesce(v_sub.trial_ends_at, v_sub.current_period_end);
    end if;
  elsif now() <= v_sub.current_period_end then
    v_access := case when v_sub.status = 'canceled' then 'canceled' else 'active' end;
    v_access_until := v_sub.current_period_end;
  elsif now() <= v_sub.grace_until then
    v_access := 'grace';
    v_access_until := v_sub.grace_until;
  else
    v_access := 'expired';
    v_access_until := v_sub.grace_until;
  end if;

  if v_access = 'expired' then
    select * into v_plan
    from public.subscription_plans
    where code = 'free' and is_active = true;
  end if;

  return jsonb_build_object(
    'status',v_access,
    'record_status',v_sub.status,
    'plan_code',v_plan.code,
    'plan_name',v_plan.name,
    'features',v_plan.features,
    'period_end',v_sub.current_period_end,
    'trial_ends_at',v_sub.trial_ends_at,
    'grace_until',v_sub.grace_until,
    'access_until',v_access_until,
    'days_remaining',greatest(0,ceil(extract(epoch from (v_access_until - now())) / 86400.0))
  );
end;
$$;

revoke all on function public.get_organization_subscription_access(uuid) from public;
grant execute on function public.get_organization_subscription_access(uuid) to authenticated;

create or replace function public.get_platform_subscription_dashboard()
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_result jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'Platform administrator access required';
  end if;

  select jsonb_build_object(
    'active_count', count(*) filter (where s.status = 'active' and now() <= s.current_period_end),
    'trial_count', count(*) filter (where s.status = 'trialing' and now() <= coalesce(s.trial_ends_at,s.current_period_end)),
    'grace_count', count(*) filter (where s.status <> 'trialing' and now() > s.current_period_end and now() <= s.grace_until),
    'expired_count', count(*) filter (
      where (s.status = 'trialing' and now() > coalesce(s.trial_ends_at,s.current_period_end))
         or now() > s.grace_until or s.status in ('expired','canceled')
    ),
    'ending_soon_count', count(*) filter (
      where s.status <> 'trialing' and s.current_period_end > now()
        and s.current_period_end <= now() + interval '7 days'
    ),
    'paid_revenue_this_month', coalesce((
      select sum(p.amount_egp) from public.subscription_payments p
      where p.status = 'paid'
        and p.paid_at >= date_trunc('month', now())
        and p.paid_at < date_trunc('month', now()) + interval '1 month'
    ),0),
    'latest_subscriptions', coalesce((
      select jsonb_agg(x) from (
        select jsonb_build_object(
          'subscription_id',s2.id,
          'organization_id',o.id,
          'organization_name',o.name,
          'plan_name',pl.name,
          'status',case
            when s2.status = 'trialing' and now() <= coalesce(s2.trial_ends_at,s2.current_period_end) then 'trialing'
            when s2.status = 'trialing' then 'expired'
            when now() <= s2.current_period_end then 'active'
            when now() <= s2.grace_until then 'grace'
            else 'expired' end,
          'period_end',s2.current_period_end,
          'trial_ends_at',s2.trial_ends_at,
          'grace_until',s2.grace_until,
          'auto_renew',s2.auto_renew
        ) as x
        from public.subscriptions s2
        join public.organizations o on o.id = s2.organization_id
        join public.subscription_plans pl on pl.id = s2.plan_id
        order by s2.updated_at desc
        limit 100
      ) q
    ), '[]'::jsonb)
  ) into v_result
  from public.subscriptions s;

  return coalesce(v_result, '{}'::jsonb);
end;
$$;

revoke all on function public.get_platform_subscription_dashboard() from public;
grant execute on function public.get_platform_subscription_dashboard() to authenticated;
