create or replace function public.city_submit_service_request(p_category text,p_title text,p_details text,p_district text default null,p_contact_phone text default null,p_needed_by date default null) returns uuid
language plpgsql security definer set search_path='' as $$
declare v_id uuid; v_admin uuid:='75f6839d-7ee7-42ca-848f-b7bf4e6ac76e';
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول أولاً'; end if;
 if p_category not in ('صحة','طعام','صيانة','تعليم','تسوق','نقل','توصيل','ورش','عقارات','أخرى') then raise exception 'نوع الخدمة غير صحيح'; end if;
 if char_length(trim(coalesce(p_title,''))) not between 4 and 120 then raise exception 'اكتب عنواناً واضحاً للخدمة'; end if;
 if char_length(trim(coalesce(p_details,''))) not between 8 and 2000 then raise exception 'اكتب تفاصيل أكثر عن طلبك'; end if;
 insert into public.city_service_requests(customer_id,category,title,details,district,contact_phone,needed_by)
 values(auth.uid(),p_category,trim(p_title),trim(p_details),nullif(trim(coalesce(p_district,'')),''),nullif(trim(coalesce(p_contact_phone,'')),''),p_needed_by)
 returning id into v_id;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 select v_admin,'city_service_request_new_'||v_id::text,'new_request','طلب خدمة جديد من العبور الجديدة',trim(p_title)||' · القسم: '||p_category,'./city-admin.html',jsonb_build_object('request_id',v_id,'category',p_category)
 where exists(select 1 from public.platform_admins where user_id=v_admin);
 return v_id;
end; $$;

create or replace function public.city_admin_set_request_status(p_request_id uuid,p_status text,p_admin_note text default null) returns boolean
language plpgsql security definer set search_path='' as $$
declare v_customer uuid; v_title text; v_old_status text;
begin
 if not (select private.is_platform_admin()) then raise exception 'غير مصرح'; end if;
 if p_status not in ('new','reviewing','matched','closed','cancelled') then raise exception 'حالة غير صحيحة'; end if;
 select customer_id,title,status into v_customer,v_title,v_old_status from public.city_service_requests where id=p_request_id for update;
 if not found then return false; end if;
 update public.city_service_requests set status=p_status,admin_note=nullif(trim(coalesce(p_admin_note,'')),''),updated_at=now() where id=p_request_id;
 if v_old_status is distinct from p_status then
  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  values(v_customer,'city_service_status_'||p_request_id::text||'_'||p_status||'_'||extract(epoch from clock_timestamp())::bigint,'system','تحديث طلب الخدمة', 'تم تحديث حالة طلبك: '||v_title||' — '||case p_status when 'reviewing' then 'قيد المتابعة' when 'matched' then 'تم توفير مقدم خدمة' when 'closed' then 'تم إغلاق الطلب' when 'cancelled' then 'تم إلغاء الطلب' else 'تمت إعادة فتح الطلب' end,'./obour.html#request-service',jsonb_build_object('request_id',p_request_id,'status',p_status,'admin_note',p_admin_note));
 end if;
 return true;
end; $$;