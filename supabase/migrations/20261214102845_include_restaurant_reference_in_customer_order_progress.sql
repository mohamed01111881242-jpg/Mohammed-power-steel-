
drop function if exists public.list_customer_food_order_progress(uuid[]);
create function public.list_customer_food_order_progress(p_request_ids uuid[])
returns table(request_id uuid,restaurant_organization_id uuid,restaurant_name text,restaurant_status text,prep_minutes integer,kitchen_updated_at timestamptz)
language plpgsql stable security definer set search_path=''
as $function$
begin
 if (select auth.uid()) is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if coalesce(cardinality(p_request_ids),0)>100 then raise exception 'Too many request IDs'; end if;
 return query
 select r.id,o.id,o.name,coalesce(op.status,'confirmed'),coalesce(op.prep_minutes,20),op.updated_at
 from public.service_requests r
 join public.organizations o on o.id=r.targeted_provider_organization_id and o.account_type='restaurant'
 join public.offers a on a.request_id=r.id and a.provider_organization_id=o.id and a.status='accepted'
 left join public.restaurant_order_operations op on op.request_id=r.id and op.restaurant_organization_id=o.id
 where r.id=any(coalesce(p_request_ids,'{}'::uuid[])) and r.request_type='food_order' and r.created_by=(select auth.uid());
end;
$function$;
revoke all on function public.list_customer_food_order_progress(uuid[]) from public,anon;
grant execute on function public.list_customer_food_order_progress(uuid[]) to authenticated;
