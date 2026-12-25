
create or replace function public.list_customer_food_order_progress(p_request_ids uuid[])
returns table(request_id uuid,restaurant_name text,restaurant_status text,prep_minutes integer,kitchen_updated_at timestamptz)
language plpgsql stable security definer set search_path=''
as $function$
begin
 if (select auth.uid()) is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if coalesce(cardinality(p_request_ids),0)>100 then raise exception 'Too many request IDs'; end if;
 return query
 select r.id,o.name,coalesce(op.status,'confirmed'),coalesce(op.prep_minutes,20),op.updated_at
 from public.service_requests r
 join public.organizations o on o.id=r.targeted_provider_organization_id and o.account_type='restaurant'
 left join public.restaurant_order_operations op on op.request_id=r.id and op.restaurant_organization_id=o.id
 where r.id=any(coalesce(p_request_ids,'{}'::uuid[])) and r.request_type='food_order' and r.created_by=(select auth.uid());
end;
$function$;
revoke all on function public.list_customer_food_order_progress(uuid[]) from public,anon;
grant execute on function public.list_customer_food_order_progress(uuid[]) to authenticated;

create or replace function public.get_restaurant_dashboard_metrics(p_restaurant_organization_id uuid,p_days integer default 7)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_result jsonb;
begin
 if (select auth.uid()) is null
  or not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])
  or not exists(select 1 from public.organizations where id=p_restaurant_organization_id and account_type='restaurant') then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;
 with accepted as (
  select r.id,r.created_at,coalesce(op.status,'confirmed') stage,coalesce(lines.total,0)::numeric food_total
  from public.service_requests r
  join public.offers a on a.request_id=r.id and a.provider_organization_id=p_restaurant_organization_id and a.status='accepted'
  left join public.restaurant_order_operations op on op.request_id=r.id and op.restaurant_organization_id=p_restaurant_organization_id
  left join lateral(select sum(i.line_total_egp)::numeric total from public.restaurant_order_items i where i.request_id=r.id and i.restaurant_organization_id=p_restaurant_organization_id) lines on true
  where r.request_type='food_order' and r.targeted_provider_organization_id=p_restaurant_organization_id
 ), daily as (
  select d::date as day_date,coalesce(sum(a.food_total),0)::numeric as day_total,count(a.id)::integer as order_count
  from generate_series(current_date-greatest(1,least(coalesce(p_days,7),30))+1,current_date,interval '1 day') d
  left join accepted a on a.created_at >= d and a.created_at < d+interval '1 day'
  group by d::date
 ), ratings as (
  select count(*)::integer as rating_count,coalesce(round(avg(r.rating)::numeric,2),0)::numeric as rating_average
  from public.provider_reviews r where r.provider_organization_id=p_restaurant_organization_id and r.is_approved=true and r.moderation_status='approved'
 )
 select jsonb_build_object(
  'orders_total',(select count(*) from accepted),
  'orders_waiting',(select count(*) from accepted where stage='confirmed'),
  'orders_preparing',(select count(*) from accepted where stage='preparing'),
  'orders_ready',(select count(*) from accepted where stage='ready'),
  'food_value_total',(select coalesce(sum(food_total),0) from accepted),
  'average_order_value',(select coalesce(round(avg(food_total),2),0) from accepted),
  'ratings_count',(select rating_count from ratings),
  'average_rating',(select rating_average from ratings),
  'daily',coalesce((select jsonb_agg(jsonb_build_object('day',day_date,'orders',order_count,'food_value',day_total) order by day_date) from daily),'[]'::jsonb)
 ) into v_result;
 return v_result;
end;
$function$;
revoke all on function public.get_restaurant_dashboard_metrics(uuid,integer) from public,anon;
grant execute on function public.get_restaurant_dashboard_metrics(uuid,integer) to authenticated;
