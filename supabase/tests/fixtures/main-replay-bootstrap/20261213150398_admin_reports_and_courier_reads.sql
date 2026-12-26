-- Disposable replay prerequisites copied from the hosted catalog.
-- These public SECURITY DEFINER implementations are moved to private by the
-- canonical migrations 20261213150538 and 20261213150623.
CREATE OR REPLACE FUNCTION public.admin_get_platform_operations_report()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
declare v jsonb;
begin
 if auth.uid() is null or not public.admin_check_platform_permission('reports.read') then
  raise exception 'Reports read permission required' using errcode='42501';
 end if;
 select jsonb_build_object(
  'users_total',(select count(*) from auth.users),
  'organizations_total',(select count(*) from public.organizations),
  'organizations_listed',(select count(*) from public.organizations where is_listed=true),
  'requests_total',(select count(*) from public.service_requests),
  'requests_open',(select count(*) from public.service_requests where status='open'),
  'requests_in_progress',(select count(*) from public.service_requests where status='in_progress'),
  'offers_total',(select count(*) from public.offers),
  'offers_accepted',(select count(*) from public.offers where status='accepted'),
  'delivery_open',(select count(*) from public.service_requests where request_type='delivery' and status in ('open','in_progress')),
  'couriers_total',(select count(*) from public.platform_courier_profiles)+(select count(distinct courier_user_id) from public.delivery_courier_profiles),
  'couriers_available',(select count(*) from public.platform_courier_presence where is_available=true)+(select count(*) from public.delivery_courier_presence where is_available=true),
  'support_open',(select count(*) from public.courier_support_tickets where status not in ('resolved','closed')),
  'sos_open',(select count(*) from public.courier_sos_alerts where status in ('open','acknowledged')),
  'generated_at',now()
 ) into v;
 return coalesce(v,'{}'::jsonb);
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_get_platform_subscription_dashboard()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
declare v_result jsonb;
begin
 if auth.uid() is null or not public.admin_check_platform_permission('subscriptions.read') then
  raise exception 'Subscription read permission required' using errcode='42501';
 end if;
 select jsonb_build_object(
  'active_count',count(*) filter(where s.status='active' and now()<=s.current_period_end),
  'trial_count',count(*) filter(where s.status='trialing' and now()<=coalesce(s.trial_ends_at,s.current_period_end)),
  'grace_count',count(*) filter(where s.status<>'trialing' and now()>s.current_period_end and now()<=s.grace_until),
  'expired_count',count(*) filter(where (s.status='trialing' and now()>coalesce(s.trial_ends_at,s.current_period_end)) or now()>s.grace_until or s.status in ('expired','canceled')),
  'ending_soon_count',count(*) filter(where s.status<>'trialing' and s.current_period_end>now() and s.current_period_end<=now()+interval '7 days'),
  'paid_revenue_this_month',coalesce((select sum(p.amount_egp) from public.subscription_payments p where p.status='paid' and p.paid_at>=date_trunc('month',now()) and p.paid_at<date_trunc('month',now())+interval '1 month'),0),
  'latest_subscriptions',coalesce((select jsonb_agg(x) from (
   select jsonb_build_object(
    'subscription_id',s2.id,'organization_id',o.id,'organization_name',o.name,'plan_name',pl.name,
    'status',case when s2.status='trialing' and now()<=coalesce(s2.trial_ends_at,s2.current_period_end) then 'trialing'
     when s2.status='trialing' then 'expired' when now()<=s2.current_period_end then 'active'
     when now()<=s2.grace_until then 'grace' else 'expired' end,
    'period_end',s2.current_period_end,'trial_ends_at',s2.trial_ends_at,'grace_until',s2.grace_until,'auto_renew',s2.auto_renew
   ) as x
   from public.subscriptions s2 join public.organizations o on o.id=s2.organization_id
   join public.subscription_plans pl on pl.id=s2.plan_id
   order by s2.updated_at desc limit 100
  ) q),'[]'::jsonb)
 ) into v_result from public.subscriptions s;
 return coalesce(v_result,'{}'::jsonb);
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_list_all_couriers()
RETURNS TABLE(user_id uuid,email text,display_name text,phone text,courier_type text,organization_id uuid,organization_name text,company_status text,approval_status text,is_available boolean,current_city text,last_seen_at timestamptz,active_tasks bigint,created_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
begin
 if auth.uid() is null or not public.admin_check_platform_permission('couriers.read') then
  raise exception 'Courier read permission required' using errcode='42501';
 end if;
 return query
 select m.user_id,u.email::text,
  coalesce(nullif(cp.display_name,''),nullif(pr.full_name,''),u.email::text),
  coalesce(cp.phone,pr.phone),'company'::text,
  m.organization_id,o.name,coalesce(cp.company_status,'active'),null::text,
  coalesce(dp.is_available,false),dp.current_city,dp.last_seen_at,
  (select count(*) from public.delivery_courier_assignments a
   where a.provider_organization_id=m.organization_id and a.courier_user_id=m.user_id
    and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer')),
  m.created_at
 from public.memberships m
 join auth.users u on u.id=m.user_id
 join public.organizations o on o.id=m.organization_id
 left join public.delivery_courier_profiles cp on cp.organization_id=m.organization_id and cp.courier_user_id=m.user_id
 left join public.profiles pr on pr.id=m.user_id
 left join public.delivery_courier_presence dp on dp.organization_id=m.organization_id and dp.user_id=m.user_id
 where m.member_role='staff' and o.account_type='delivery_company'
 union all
 select p.user_id,u.email::text,p.display_name,p.phone,'free'::text,
  null::uuid,null::text,null::text,p.approval_status,
  coalesce(pp.is_available,false),pp.current_city,pp.last_seen_at,
  (select count(*) from public.platform_delivery_assignments a
   where a.courier_user_id=p.user_id and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer')),
  p.created_at
 from public.platform_courier_profiles p
 join auth.users u on u.id=p.user_id
 left join public.platform_courier_presence pp on pp.user_id=p.user_id
 order by 14 desc nulls last;
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_list_courier_live_map_points()
RETURNS TABLE(user_id uuid,email text,display_name text,courier_type text,organization_id uuid,organization_name text,latitude double precision,longitude double precision,is_available boolean,current_city text,last_seen_at timestamptz,active_tasks bigint)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
begin
 if auth.uid() is null or not public.admin_check_platform_permission('couriers.read') then
  raise exception 'Courier read permission required' using errcode='42501';
 end if;
 return query
 select m.user_id,u.email::text,
  coalesce(nullif(cp.display_name,''),nullif(pr.full_name,''),u.email::text),
  'company'::text,m.organization_id,o.name,dp.current_latitude,dp.current_longitude,
  coalesce(dp.is_available,false),dp.current_city,dp.last_seen_at,
  (select count(*) from public.delivery_courier_assignments a
   where a.provider_organization_id=m.organization_id and a.courier_user_id=m.user_id
    and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer'))
 from public.memberships m join auth.users u on u.id=m.user_id
 join public.organizations o on o.id=m.organization_id
 left join public.profiles pr on pr.id=m.user_id
 left join public.delivery_courier_profiles cp on cp.organization_id=m.organization_id and cp.courier_user_id=m.user_id
 left join public.delivery_courier_presence dp on dp.organization_id=m.organization_id and dp.user_id=m.user_id
 where m.member_role='staff' and o.account_type='delivery_company'
  and dp.current_latitude is not null and dp.current_longitude is not null
 union all
 select p.user_id,u.email::text,p.display_name,'free'::text,null::uuid,null::text,
  pp.current_latitude,pp.current_longitude,coalesce(pp.is_available,false),pp.current_city,pp.last_seen_at,
  (select count(*) from public.platform_delivery_assignments a
   where a.courier_user_id=p.user_id and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer'))
 from public.platform_courier_profiles p join auth.users u on u.id=p.user_id
 left join public.platform_courier_presence pp on pp.user_id=p.user_id
 where pp.current_latitude is not null and pp.current_longitude is not null
 order by 10 desc nulls last;
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_list_courier_reliability_alerts()
RETURNS TABLE(user_id uuid,courier_type text,organization_id uuid,display_name text,rejected_count bigint,late_count bigint,no_response_count bigint,total_events bigint)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
begin
 if auth.uid() is null or not public.admin_check_platform_permission('couriers.read') then
  raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
 end if;
 return query
 select e.courier_user_id,
  case when e.organization_id is null then 'free'::text else 'company'::text end,
  e.organization_id,
  coalesce(nullif(cp.display_name,''),nullif(pp.display_name,''),nullif(pr.full_name,''),u.email::text),
  count(*) filter(where e.event_type='rejected'),
  count(*) filter(where e.event_type='late_pickup'),
  count(*) filter(where e.event_type='no_response'),
  count(*)
 from public.courier_reliability_events e
 join auth.users u on u.id=e.courier_user_id
 left join public.delivery_courier_profiles cp on cp.courier_user_id=e.courier_user_id and cp.organization_id=e.organization_id
 left join public.platform_courier_profiles pp on pp.user_id=e.courier_user_id
 left join public.profiles pr on pr.id=e.courier_user_id
 where e.status='recorded' and e.created_at>=now()-interval '30 days'
 group by e.courier_user_id,e.organization_id,u.email,cp.display_name,pp.display_name,pr.full_name
 having count(*) filter(where e.event_type='rejected')>=2
  or count(*) filter(where e.event_type='late_pickup')>=2
  or count(*) filter(where e.event_type='no_response')>=2
  or count(*)>=3
 order by count(*) desc;
end;
$function$;
