
create or replace function private.enforce_subscription_limits()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_org_id uuid;
  v_metric text;
  v_limit integer;
  v_used integer;
  v_access jsonb;
  v_features jsonb;
begin
  -- Trusted server-side jobs may bypass customer-facing plan quotas.
  if (select auth.uid()) is null then
    return new;
  end if;

  if tg_table_name = 'service_requests' then
    v_org_id := new.organization_id;
    v_metric := 'monthly_requests';
  elsif tg_table_name = 'offers' then
    v_org_id := new.provider_organization_id;
    v_metric := 'monthly_offers';
  elsif tg_table_name = 'memberships' then
    v_org_id := new.organization_id;
    v_metric := 'team_members';
  else
    raise exception 'Unsupported quota table';
  end if;

  v_access := public.get_organization_subscription_access(v_org_id);
  v_features := coalesce(v_access -> 'features', '{}'::jsonb);
  v_limit := coalesce(nullif(v_features ->> v_metric, '')::integer, 2147483647);

  if tg_table_name = 'service_requests' then
    select count(*)::integer into v_used
    from public.service_requests r
    where r.organization_id = v_org_id
      and r.created_at >= date_trunc('month', now());
  elsif tg_table_name = 'offers' then
    select count(*)::integer into v_used
    from public.offers o
    where o.provider_organization_id = v_org_id
      and o.created_at >= date_trunc('month', now());
  else
    select count(*)::integer into v_used
    from public.memberships m
    where m.organization_id = v_org_id;
  end if;

  if v_used >= v_limit then
    raise exception using
      errcode = 'P0001',
      message = case v_metric
        when 'monthly_requests' then 'تم الوصول إلى الحد الشهري للطلبات في باقتك. يمكنك ترقية الاشتراك للمتابعة.'
        when 'monthly_offers' then 'تم الوصول إلى الحد الشهري للعروض في باقتك. يمكنك ترقية الاشتراك للمتابعة.'
        else 'تم الوصول إلى الحد الأقصى لأعضاء الفريق في باقتك. يمكنك ترقية الاشتراك لإضافة أعضاء.'
      end;
  end if;

  return new;
end;
$$;

drop trigger if exists enforce_request_plan_limit on public.service_requests;
create trigger enforce_request_plan_limit
before insert on public.service_requests
for each row execute function private.enforce_subscription_limits();

drop trigger if exists enforce_offer_plan_limit on public.offers;
create trigger enforce_offer_plan_limit
before insert on public.offers
for each row execute function private.enforce_subscription_limits();

drop trigger if exists enforce_membership_plan_limit on public.memberships;
create trigger enforce_membership_plan_limit
before insert on public.memberships
for each row execute function private.enforce_subscription_limits();

revoke all on function private.enforce_subscription_limits() from public, anon, authenticated;
