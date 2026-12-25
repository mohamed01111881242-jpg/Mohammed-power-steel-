
create or replace function public.get_my_platform_courier_profile()
returns table(display_name text,phone text,vehicle_type text,service_areas text[],approval_status text,
 is_available boolean,current_city text,last_seen_at timestamptz,location_permission text)
language sql stable security definer set search_path=''
as $fn$
 select p.display_name,p.phone,p.vehicle_type,p.service_areas,p.approval_status,
  coalesce(pr.is_available,false),pr.current_city,pr.last_seen_at,coalesce(pr.location_permission,'unknown')
 from public.platform_courier_profiles p
 left join public.platform_courier_presence pr on pr.user_id=p.user_id
 where p.user_id=(select auth.uid());
$fn$;
revoke all on function public.get_my_platform_courier_profile() from public,anon;
grant execute on function public.get_my_platform_courier_profile() to authenticated;

create or replace function public.update_platform_delivery_status(
 p_assignment_id uuid,p_next_status text
) returns jsonb language plpgsql security definer set search_path=''
as $fn$
declare v_user uuid := (select auth.uid()); v_a public.platform_delivery_assignments%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select * into v_a from public.platform_delivery_assignments where id=p_assignment_id for update;
 if v_a.id is null or v_a.courier_user_id<>v_user then raise exception 'هذه المهمة ليست مسندة إليك' using errcode='42501'; end if;
 if not ((v_a.status='accepted' and p_next_status='heading_to_pickup')
  or (v_a.status='heading_to_pickup' and p_next_status='picked_up')
  or (v_a.status='picked_up' and p_next_status='heading_to_customer')
  or (v_a.status='heading_to_customer' and p_next_status='delivered')
  or (v_a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer') and p_next_status='failed')) then
  raise exception 'تسلسل حالة المهمة غير صحيح';
 end if;
 update public.platform_delivery_assignments set status=p_next_status,
  picked_up_at=case when p_next_status='picked_up' then now() else picked_up_at end,
  delivered_at=case when p_next_status='delivered' then now() else delivered_at end,
  updated_at=now() where id=v_a.id;
 insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type)
 values(v_a.id,v_user,p_next_status);
 if p_next_status='delivered' then
  perform private.queue_maaref_notification((select created_by from public.service_requests where id=v_a.delivery_request_id),
   'platform-delivery-complete:'||v_a.delivery_request_id::text,'delivery','تم تسليم طلب التوصيل',
   'تم تأكيد تسليم طلبك بواسطة مندوب معارف.','customer.html',
   jsonb_build_object('request_id',v_a.delivery_request_id,'assignment_id',v_a.id));
 elsif p_next_status='failed' then
  perform public.dispatch_next_platform_courier(v_a.delivery_request_id);
 end if;
 return jsonb_build_object('state',p_next_status);
end;
$fn$;
revoke all on function public.update_platform_delivery_status(uuid,text) from public,anon;
grant execute on function public.update_platform_delivery_status(uuid,text) to authenticated;
