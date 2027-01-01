
create or replace function public.admin_dispatch_restaurant_food_courier(p_food_order_request_id uuid)
returns jsonb
language plpgsql
security definer
set search_path=''
as $$
declare v_delivery_id uuid; v_result jsonb;
begin
 if auth.uid() is null or not public.admin_check_platform_permission('delivery.manage') then
  raise exception 'Delivery manage permission required' using errcode='42501';
 end if;
 select d.id into v_delivery_id
 from public.service_requests d
 join public.service_requests f on f.id=d.parent_request_id and f.request_type='food_order'
 join public.restaurant_order_operations op on op.request_id=f.id and op.status='ready'
 where f.id=p_food_order_request_id and d.request_type='delivery'
  and d.status in ('open','in_progress')
 order by d.created_at desc limit 1;
 if v_delivery_id is null then
  return jsonb_build_object('state','delivery_task_missing','message','لا توجد مهمة توصيل مفتوحة. تأكد من حفظ نقطة استلام المطعم وإنشاء المهمة من بوابة المطعم.');
 end if;
 v_result:=private.dispatch_ready_restaurant_food_order(v_delivery_id);
 insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
 values(auth.uid(),'restaurant.delivery.manual_dispatch_attempt','service_request',v_delivery_id,
  jsonb_build_object('food_order_request_id',p_food_order_request_id,'result',v_result,'source','admin_dashboard'));
 return v_result||jsonb_build_object('delivery_request_id',v_delivery_id);
end;
$$;
revoke all on function public.admin_dispatch_restaurant_food_courier(uuid) from public,anon;
grant execute on function public.admin_dispatch_restaurant_food_courier(uuid) to authenticated;
