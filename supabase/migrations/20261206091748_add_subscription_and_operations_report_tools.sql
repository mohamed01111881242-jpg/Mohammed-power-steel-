
create or replace function public.admin_get_platform_subscription_dashboard()
returns jsonb
language plpgsql stable security definer set search_path=''
as $function$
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

create or replace function public.admin_get_platform_operations_report()
returns jsonb
language plpgsql stable security definer set search_path=''
as $function$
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
