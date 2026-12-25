create or replace function public.request_delivery_handoff_code(p_assignment_id uuid,p_source text)
returns jsonb
language plpgsql
security definer
set search_path to 'public','auth','private','extensions','pg_temp'
as $function$
declare
 v_request uuid;v_parent_request uuid;v_courier uuid;v_status text;v_requester uuid;
 v_bytes bytea;v_rand bigint;v_code text;v_hash text;v_expiry timestamptz;
 v_old public.delivery_handoff_codes%rowtype;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if p_source='company' then
  select delivery_request_id,courier_user_id,status into v_request,v_courier,v_status
  from public.delivery_courier_assignments where id=p_assignment_id for update;
 elsif p_source='platform' then
  select delivery_request_id,courier_user_id,status into v_request,v_courier,v_status
  from public.platform_delivery_assignments where id=p_assignment_id for update;
 else raise exception 'مصدر المهمة غير صالح'; end if;
 if v_courier is distinct from auth.uid() or v_status<>'heading_to_customer' then
  raise exception 'يمكن طلب رمز التسليم بعد الوصول لمرحلة التوجه للمستلم فقط';
 end if;

 select coalesce(parent.id,r.id),coalesce(parent.created_by,r.created_by)
 into v_parent_request,v_requester
 from public.service_requests r
 left join public.service_requests parent on parent.id=r.parent_request_id
 where r.id=v_request and r.request_type='delivery';

 if v_requester is null then raise exception 'بيانات صاحب الطلب غير متاحة'; end if;

 select * into v_old from public.delivery_handoff_codes
 where assignment_source=p_source and assignment_id=p_assignment_id for update;
 if found and v_old.used_at is not null then raise exception 'تم استخدام رمز التسليم بالفعل'; end if;
 if found and v_old.sent_at>now()-interval '90 seconds' then raise exception 'تم إرسال الرمز مؤخرًا؛ انتظر قليلًا قبل إعادة الإرسال'; end if;

 v_bytes:=extensions.gen_random_bytes(4);
 v_rand:=('x'||encode(v_bytes,'hex'))::bit(32)::bigint;
 v_code:=lpad((100000+(v_rand%900000))::text,6,'0');
 v_hash:=encode(extensions.digest(v_code,'sha256'),'hex');
 v_expiry:=now()+interval '30 minutes';

 insert into public.delivery_handoff_codes(
  assignment_source,assignment_id,delivery_request_id,courier_user_id,requester_user_id,
  code_hash,sent_at,expires_at,used_at
 ) values(p_source,p_assignment_id,v_request,auth.uid(),v_requester,v_hash,now(),v_expiry,null)
 on conflict(assignment_source,assignment_id) do update set
  code_hash=excluded.code_hash,sent_at=now(),expires_at=excluded.expires_at,used_at=null,updated_at=now();

 perform private.queue_maaref_notification(
  v_requester,
  'delivery_handoff_code:'||p_source||':'||p_assignment_id::text||':'||to_char(now(),'YYYYMMDDHH24MI'),
  'delivery_handoff','رمز تأكيد تسليم طلبك',
  'رمز تسليم طلبك هو: '||v_code||'. أعطه للمندوب بعد استلام الطرد فقط. الرمز صالح لمدة 30 دقيقة ولا تشاركه قبل استلامك للطلب.',
  'customer.html',
  jsonb_build_object('request_id',v_parent_request,'delivery_request_id',v_request,'assignment_id',p_assignment_id,'expires_at',v_expiry)
 );
 return jsonb_build_object('sent',true,'expires_at',v_expiry,'message','تم إرسال الرمز إلى العميل');
end
$function$;

create or replace function public.submit_delivery_handoff_proof(
 p_assignment_id uuid,p_source text,p_recipient_name text,p_confirmation_code text,
 p_latitude double precision,p_longitude double precision,
 p_photo_url text default null,p_signature_text text default null,p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path to 'public','auth','private','extensions','storage','pg_temp'
as $function$
declare
 v_request uuid;v_parent_request uuid;v_courier uuid;v_status text;v_requester uuid;
 v_code public.delivery_handoff_codes%rowtype;v_proof uuid;v_signature jsonb;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if length(trim(coalesce(p_recipient_name,'')))<2 then raise exception 'أدخل اسم مستلم الطرد'; end if;
 if p_confirmation_code !~ '^[0-9]{6}$' then raise exception 'رمز التسليم يجب أن يتكون من 6 أرقام'; end if;
 if p_latitude is null or p_longitude is null or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then
  raise exception 'يجب تفعيل الموقع لتوثيق التسليم';
 end if;

 if p_source='company' then
  select delivery_request_id,courier_user_id,status into v_request,v_courier,v_status
  from public.delivery_courier_assignments where id=p_assignment_id for update;
 elsif p_source='platform' then
  select delivery_request_id,courier_user_id,status into v_request,v_courier,v_status
  from public.platform_delivery_assignments where id=p_assignment_id for update;
 else raise exception 'مصدر المهمة غير صالح'; end if;

 if v_courier is distinct from auth.uid() or v_status<>'heading_to_customer' then
  raise exception 'هذه المهمة ليست في حالة تسمح بتأكيد التسليم';
 end if;

 select coalesce(parent.id,r.id),coalesce(parent.created_by,r.created_by)
 into v_parent_request,v_requester
 from public.service_requests r
 left join public.service_requests parent on parent.id=r.parent_request_id
 where r.id=v_request and r.request_type='delivery';

 if v_requester is null then raise exception 'بيانات صاحب الطلب غير متاحة'; end if;

 if p_photo_url is null
  or split_part(p_photo_url,'/',1)<>auth.uid()::text
  or split_part(p_photo_url,'/',2)<>p_assignment_id::text
  or split_part(p_photo_url,'/',3)=''
  or position('/' in split_part(p_photo_url,'/',3))>0
  or not exists(select 1 from storage.objects where bucket_id='courier-handoff-proofs' and name=p_photo_url) then
  raise exception 'صورة إثبات التسليم مطلوبة ويجب أن تكون محفوظة في المساحة الخاصة لهذه المهمة';
 end if;

 if p_signature_text is null or length(trim(p_signature_text))<10 then raise exception 'توقيع المستلم مطلوب'; end if;
 begin v_signature:=p_signature_text::jsonb;
 exception when others then raise exception 'صيغة توقيع المستلم غير صالحة'; end;
 if jsonb_typeof(v_signature->'s')<>'array' or jsonb_array_length(v_signature->'s')=0 then
  raise exception 'توقيع المستلم غير مكتمل';
 end if;

 select * into v_code from public.delivery_handoff_codes
 where assignment_source=p_source and assignment_id=p_assignment_id and courier_user_id=auth.uid()
 for update;
 if not found or v_code.used_at is not null or v_code.expires_at<=now() then
  raise exception 'رمز التسليم غير موجود أو منتهي؛ اطلب رمزًا جديدًا من العميل';
 end if;
 if v_code.requester_user_id is distinct from v_requester
  or v_code.code_hash<>encode(extensions.digest(p_confirmation_code,'sha256'),'hex') then
  raise exception 'رمز التسليم غير صحيح';
 end if;

 insert into public.delivery_handoff_proofs(
  assignment_source,assignment_id,delivery_request_id,courier_user_id,requester_user_id,
  recipient_name,proof_photo_url,signature_text,note,latitude,longitude
 ) values(
  p_source,p_assignment_id,v_request,auth.uid(),v_requester,trim(p_recipient_name),
  p_photo_url,left(coalesce(p_signature_text,''),3000),left(coalesce(p_note,''),1000),
  p_latitude,p_longitude
 ) returning id into v_proof;

 update public.delivery_handoff_codes set used_at=now(),updated_at=now() where id=v_code.id;

 if p_source='company' then
  update public.delivery_courier_assignments set status='delivered',delivered_at=now(),updated_at=now()
  where id=p_assignment_id;
  insert into public.delivery_assignment_events(assignment_id,actor_user_id,event_type,event_details)
  values(p_assignment_id,auth.uid(),'delivered',jsonb_build_object('handoff_proof_id',v_proof,'recipient_name',trim(p_recipient_name),'latitude',p_latitude,'longitude',p_longitude));
 else
  update public.platform_delivery_assignments set status='delivered',delivered_at=now(),updated_at=now()
  where id=p_assignment_id;
  insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type,details)
  values(p_assignment_id,auth.uid(),'delivered',jsonb_build_object('handoff_proof_id',v_proof,'recipient_name',trim(p_recipient_name),'latitude',p_latitude,'longitude',p_longitude));
 end if;

 update public.service_requests set status='completed',updated_at=now()
 where id in (v_request,v_parent_request) and status in ('open','in_progress');

 perform private.queue_maaref_notification(
  v_requester,'delivery_handoff_completed:'||p_assignment_id::text,'delivery_handoff',
  'تم تسليم طلبك بنجاح',
  'تم تأكيد التسليم باسم '||trim(p_recipient_name)||' وتوثيق الموقع والوقت. شكرًا لاستخدامك معارف.',
  'customer.html?rate_delivery='||p_assignment_id::text||'&source='||p_source,
  jsonb_build_object('request_id',v_parent_request,'delivery_request_id',v_request,'assignment_id',p_assignment_id,'proof_id',v_proof,'recipient_name',trim(p_recipient_name))
 );
 return jsonb_build_object('status','delivered','proof_id',v_proof,'verified_at',now());
end
$function$;

revoke all on function public.request_delivery_handoff_code(uuid,text) from public,anon;
grant execute on function public.request_delivery_handoff_code(uuid,text) to authenticated;
revoke all on function public.submit_delivery_handoff_proof(uuid,text,text,text,double precision,double precision,text,text,text) from public,anon;
grant execute on function public.submit_delivery_handoff_proof(uuid,text,text,text,double precision,double precision,text,text,text) to authenticated;