-- Count active and completed courier assignment states using the live dispatch lifecycle.
create or replace function public.get_maaref_dashboard_report(p_organization_id uuid default null)
returns jsonb language plpgsql stable security invoker set search_path=''
as $$
declare v_user uuid := (select auth.uid()); v_is_admin boolean := private.is_platform_admin(); v_result jsonb;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if v_is_admin then
  select jsonb_build_object('scope','platform','period_days',30,
   'organizations_total',(select count(*) from public.organizations),
   'organizations_by_sector',coalesce((select jsonb_object_agg(account_type,cnt) from (select account_type,count(*) cnt from public.organizations group by account_type) s),'{}'::jsonb),
   'requests_total',(select count(*) from public.service_requests),'requests_open',(select count(*) from public.service_requests where status='open'),
   'requests_last_30_days',(select count(*) from public.service_requests where created_at>=now()-interval '30 days'),
   'offers_total',(select count(*) from public.offers),'offers_last_30_days',(select count(*) from public.offers where created_at>=now()-interval '30 days'),
   'offers_accepted',(select count(*) from public.offers where status in ('accepted','approved')),
   'negotiations_open',(select count(*) from public.negotiation_sessions where status not in ('agreed','cancelled')),
   'reviews_avg',(select round(avg(rating)::numeric,2) from public.provider_reviews where is_approved=true),
   'delivery_active',(select count(*) from public.delivery_courier_assignments where status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer','in_progress')),
   'delivery_completed_30d',(select count(*) from public.delivery_courier_assignments where delivered_at>=now()-interval '30 days'),
   'active_partnerships',(select count(*) from public.restaurant_delivery_partners where is_active),
   'active_pricing_rules',(select count(*) from public.delivery_pricing_rules where is_active),
   'subscriptions_active',(select count(*) from public.subscriptions where status in ('active','trialing'))) into v_result;
  return v_result;
 end if;
 if p_organization_id is not null then
  if not private.is_org_member(p_organization_id) then raise exception 'Organization membership required' using errcode='42501'; end if;
  select jsonb_build_object('scope','organization','period_days',30,'organization_id',p_organization_id,
   'requests_total',(select count(*) from public.service_requests where organization_id=p_organization_id),
   'requests_open',(select count(*) from public.service_requests where organization_id=p_organization_id and status='open'),
   'requests_last_30_days',(select count(*) from public.service_requests where organization_id=p_organization_id and created_at>=now()-interval '30 days'),
   'offers_sent',(select count(*) from public.offers where provider_organization_id=p_organization_id),
   'offers_last_30_days',(select count(*) from public.offers where provider_organization_id=p_organization_id and created_at>=now()-interval '30 days'),
   'offers_accepted',(select count(*) from public.offers where provider_organization_id=p_organization_id and status in ('accepted','approved')),
   'rating_avg',(select round(avg(rating)::numeric,2) from public.provider_reviews where provider_organization_id=p_organization_id and is_approved=true),
   'rating_count',(select count(*) from public.provider_reviews where provider_organization_id=p_organization_id and is_approved=true),
   'negotiations_open',(select count(*) from public.negotiation_sessions where provider_organization_id=p_organization_id and status not in ('agreed','cancelled')),
   'delivery_completed_30d',(select count(*) from public.delivery_courier_assignments where provider_organization_id=p_organization_id and delivered_at>=now()-interval '30 days')) into v_result;
  return v_result;
 end if;
 if exists(select 1 from public.delivery_courier_assignments where courier_user_id=v_user) then
  select jsonb_build_object('scope','courier','period_days',30,
   'deliveries_total',(select count(*) from public.delivery_courier_assignments where courier_user_id=v_user),
   'deliveries_active',(select count(*) from public.delivery_courier_assignments where courier_user_id=v_user and status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer','in_progress')),
   'deliveries_completed',(select count(*) from public.delivery_courier_assignments where courier_user_id=v_user and delivered_at is not null),
   'deliveries_completed_30d',(select count(*) from public.delivery_courier_assignments where courier_user_id=v_user and delivered_at>=now()-interval '30 days'),
   'deliveries_declined',(select count(*) from public.delivery_courier_assignments where courier_user_id=v_user and status in ('declined','expired'))) into v_result;
  return v_result;
 end if;
 select jsonb_build_object('scope','customer','period_days',30,
  'requests_total',(select count(*) from public.service_requests where created_by=v_user),
  'requests_open',(select count(*) from public.service_requests where created_by=v_user and status='open'),
  'requests_completed',(select count(*) from public.service_requests where created_by=v_user and status='completed'),
  'requests_last_30_days',(select count(*) from public.service_requests where created_by=v_user and created_at>=now()-interval '30 days'),
  'offers_received',(select count(*) from public.offers o join public.service_requests r on r.id=o.request_id where r.created_by=v_user),
  'offers_accepted',(select count(*) from public.offers o join public.service_requests r on r.id=o.request_id where r.created_by=v_user and o.status in ('accepted','approved'))) into v_result;
 return v_result;
end; $$;
revoke all on function public.get_maaref_dashboard_report(uuid) from public,anon;
grant execute on function public.get_maaref_dashboard_report(uuid) to authenticated;