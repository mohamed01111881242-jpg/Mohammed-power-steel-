create or replace function public.city_admin_match_provider(p_request_id uuid,p_organization_id uuid,p_admin_note text default null)
returns boolean language plpgsql security definer set search_path='' as $$
declare v_request public.city_service_requests; v_org public.organizations;
begin
 if not (select private.is_platform_admin()) then raise exception 'غير مصرح للإدارة'; end if;
 select * into v_request from public.city_service_requests where id=p_request_id for update;
 if not found then raise exception 'طلب الخدمة غير موجود'; end if;
 select * into v_org from public.organizations where id=p_organization_id and is_listed=true;
 if not found then raise exception 'مقدم الخدمة غير موجود أو غير معلن'; end if;
 update public.city_service_requests set matched_organization_id=v_org.id,status='matched',admin_note=nullif(trim(coalesce(p_admin_note,'')),''),updated_at=now() where id=p_request_id;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(v_request.customer_id,'city_provider_match_'||v_request.id::text||'_'||extract(epoch from clock_timestamp())::bigint,'system','تم ترشيح مقدم خدمة لطلبك','تم ترشيح '||v_org.name||' لطلبك. يمكنك التواصل معه من خلال بياناته في معارف.','./obour.html#request-service',jsonb_build_object('request_id',v_request.id,'organization_id',v_org.id,'organization_name',v_org.name,'phone',v_org.phone,'whatsapp_phone',v_org.whatsapp_phone));
 return true;
end; $$;
revoke all on function public.city_admin_match_provider(uuid,uuid,text) from public,anon;
grant execute on function public.city_admin_match_provider(uuid,uuid,text) to authenticated;