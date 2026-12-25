CREATE OR REPLACE FUNCTION public.respond_to_platform_delivery_offer(p_assignment_id uuid, p_decision text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid := (select auth.uid()); v_a public.platform_delivery_assignments%rowtype; v_d public.platform_delivery_dispatch_attempts%rowtype; v_elapsed_seconds numeric:=0; v_next_dispatch jsonb;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_decision not in ('accepted','declined') then raise exception 'Invalid decision'; end if;
 select * into v_a from public.platform_delivery_assignments where id=p_assignment_id for update;
 if v_a.id is null or v_a.courier_user_id<>v_user then raise exception 'هذه المهمة ليست مسندة إليك' using errcode='42501'; end if;
 if v_a.status<>'offered' then return jsonb_build_object('state',v_a.status); end if;
 select * into v_d from public.platform_delivery_dispatch_attempts where assignment_id=v_a.id and courier_user_id=v_user and outcome='offered' order by attempt_number desc limit 1 for update;
 if v_d.id is null or v_d.expires_at<=now() then
  if v_d.id is not null then
   v_elapsed_seconds:=greatest(0,extract(epoch from(now()-v_d.offered_at)));
   update public.platform_delivery_dispatch_attempts set outcome='no_response',responded_at=now() where id=v_d.id;
   insert into public.platform_courier_response_metrics(user_id,response_score,missed_offers,late_seconds_total)
   values(v_user,greatest(0,100-(v_elapsed_seconds*0.10)),1,ceil(v_elapsed_seconds)::bigint)
   on conflict(user_id) do update set
    response_score=greatest(0,public.platform_courier_response_metrics.response_score-(v_elapsed_seconds*0.10)),
    missed_offers=public.platform_courier_response_metrics.missed_offers+1,
    late_seconds_total=public.platform_courier_response_metrics.late_seconds_total+ceil(v_elapsed_seconds)::bigint,
    updated_at=now();
  end if;
  update public.platform_delivery_assignments set status='declined',responded_at=now(),updated_at=now() where id=v_a.id;
  insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type,details)
  values(v_a.id,v_user,'offer_expired',jsonb_build_object('response_seconds',45,'elapsed_seconds',ceil(v_elapsed_seconds),'response_score_penalty',round(v_elapsed_seconds*0.10,2)));
  if exists(select 1 from public.service_requests d join public.service_requests p on p.id=d.parent_request_id and p.request_type='food_order' where d.id=v_a.delivery_request_id) then
   v_next_dispatch:=private.dispatch_ready_restaurant_food_order(v_a.delivery_request_id);
  else
   v_next_dispatch:=public.dispatch_next_platform_courier(v_a.delivery_request_id);
  end if;
  return jsonb_build_object('state','expired','next_dispatch',v_next_dispatch);
 end if;
 if p_decision in ('accepted','declined') then
  v_elapsed_seconds:=greatest(0,extract(epoch from(now()-v_d.offered_at)));
  insert into public.platform_courier_response_metrics(user_id,response_score,missed_offers,late_seconds_total)
  values(v_user,greatest(0,100-(v_elapsed_seconds*0.10)),0,ceil(v_elapsed_seconds)::bigint)
  on conflict(user_id) do update set
   response_score=greatest(0,public.platform_courier_response_metrics.response_score-(v_elapsed_seconds*0.10)),
   late_seconds_total=public.platform_courier_response_metrics.late_seconds_total+ceil(v_elapsed_seconds)::bigint,
   updated_at=now();
 end if;
 update public.platform_delivery_dispatch_attempts set outcome=case when p_decision='accepted' then 'accepted' else 'rejected' end,responded_at=now() where id=v_d.id;
 update public.platform_delivery_assignments set status=p_decision,responded_at=now(),updated_at=now() where id=v_a.id;
 insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type,details) values(v_a.id,v_user,p_decision,jsonb_build_object('attempt_number',v_d.attempt_number));
 if p_decision='accepted' then
  update public.service_requests set status='in_progress',updated_at=now() where id=v_a.delivery_request_id and status='open';
  perform private.queue_maaref_notification((select created_by from public.service_requests where id=v_a.delivery_request_id),
   'platform-delivery-accepted:'||v_a.delivery_request_id::text,'delivery','تم تأكيد مندوب طلبك',
   'قبل مندوب معارف الحر تنفيذ طلب التوصيل وسيبدأ متابعة الاستلام.','customer.html',
   jsonb_build_object('request_id',v_a.delivery_request_id,'assignment_id',v_a.id));
 else
  if exists(select 1 from public.service_requests d join public.service_requests p on p.id=d.parent_request_id and p.request_type='food_order' where d.id=v_a.delivery_request_id) then
   v_next_dispatch:=private.dispatch_ready_restaurant_food_order(v_a.delivery_request_id);
  else
   v_next_dispatch:=public.dispatch_next_platform_courier(v_a.delivery_request_id);
  end if;
 end if;
 return jsonb_build_object('state',p_decision,'next_dispatch',v_next_dispatch);
end;
$function$;