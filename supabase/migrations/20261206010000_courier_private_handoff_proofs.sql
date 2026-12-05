-- Private courier handoff proof storage and authorization.
insert into storage.buckets (id,name,public,file_size_limit,allowed_mime_types)
values ('courier-handoff-proofs','courier-handoff-proofs',false,8388608,array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public=false,file_size_limit=8388608,allowed_mime_types=excluded.allowed_mime_types;

create or replace function private.can_view_courier_handoff_photo(p_name text)
returns boolean
language sql stable security definer
set search_path=''
as $$
 select exists (
   select 1 from public.delivery_handoff_proofs p
   where p.proof_photo_url=p_name
     and (p.courier_user_id=(select auth.uid())
       or p.requester_user_id=(select auth.uid())
       or private.is_platform_admin())
 );
$$;
revoke all on function private.can_view_courier_handoff_photo(text) from public,anon;
grant execute on function private.can_view_courier_handoff_photo(text) to authenticated;

drop policy if exists courier_handoff_proofs_upload on storage.objects;
create policy courier_handoff_proofs_upload on storage.objects
for insert to authenticated
with check (
 bucket_id='courier-handoff-proofs'
 and (storage.foldername(name))[1]=(select auth.uid())::text
 and char_length((storage.foldername(name))[2])=36
 and (
   exists (
     select 1 from public.delivery_courier_assignments a
     where a.id::text=(storage.foldername(name))[2] and a.courier_user_id=(select auth.uid())
   )
   or exists (
     select 1 from public.platform_delivery_assignments a
     where a.id::text=(storage.foldername(name))[2] and a.courier_user_id=(select auth.uid())
   )
 )
);

drop policy if exists courier_handoff_proofs_read on storage.objects;
create policy courier_handoff_proofs_read on storage.objects
for select to authenticated
using (
 bucket_id='courier-handoff-proofs'
 and (
   (storage.foldername(name))[1]=(select auth.uid())::text
   or private.can_view_courier_handoff_photo(name)
 )
);

drop policy if exists courier_handoff_proofs_delete on storage.objects;
create policy courier_handoff_proofs_delete on storage.objects
for delete to authenticated
using (bucket_id='courier-handoff-proofs' and (storage.foldername(name))[1]=(select auth.uid())::text);

create or replace function public.submit_delivery_handoff_proof(
 p_assignment_id uuid,p_source text,p_recipient_name text,p_confirmation_code text,
 p_latitude double precision,p_longitude double precision,p_photo_url text default null,
 p_signature_text text default null,p_note text default null
) returns jsonb
language plpgsql security definer
set search_path to 'public','auth','private','extensions','storage','pg_temp'
as $function$
declare
 v_request uuid;v_courier uuid;v_status text;v_requester uuid;
 v_code public.delivery_handoff_codes%rowtype;v_proof uuid;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if length(trim(coalesce(p_recipient_name,'')))<2 then raise exception 'أدخل اسم مستلم الطرد'; end if;
 if p_confirmation_code !~ '^[0-9]{6}$' then raise exception 'رمز التسليم يجب أن يتكون من 6 أرقام'; end if;
 if p_latitude is null or p_longitude is null or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then raise exception 'يجب تفعيل الموقع لتوثيق التسليم'; end if;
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
 if p_photo_url is not null and (
   p_photo_url !~ ('^'||auth.uid()::text||'/'||p_assignment_id::text||'/[A-Za-z0-9._-]+$')
   or not exists(select 1 from storage.objects where bucket_id='courier-handoff-proofs' and name=p_photo_url)
 ) then raise exception 'صورة الإثبات غير موجودة أو لا تخص هذه المهمة'; end if;
 select created_by into v_requester from public.service_requests where id=v_request and request_type='delivery';
 select * into v_code from public.delivery_handoff_codes
 where assignment_source=p_source and assignment_id=p_assignment_id and courier_user_id=auth.uid() for update;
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
  p_photo_url,left(coalesce(p_signature_text,''),3000),left(coalesce(p_note,''),1000),p_latitude,p_longitude
 ) returning id into v_proof;
 update public.delivery_handoff_codes set used_at=now(),updated_at=now() where id=v_code.id;
 if p_source='company' then
  update public.delivery_courier_assignments set status='delivered',delivered_at=now(),updated_at=now() where id=p_assignment_id;
  insert into public.delivery_assignment_events(assignment_id,actor_user_id,event_type,event_details)
  values(p_assignment_id,auth.uid(),'delivered',jsonb_build_object('handoff_proof_id',v_proof,'recipient_name',trim(p_recipient_name),'latitude',p_latitude,'longitude',p_longitude));
 else
  update public.platform_delivery_assignments set status='delivered',delivered_at=now(),updated_at=now() where id=p_assignment_id;
  insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type,details)
  values(p_assignment_id,auth.uid(),'delivered',jsonb_build_object('handoff_proof_id',v_proof,'recipient_name',trim(p_recipient_name),'latitude',p_latitude,'longitude',p_longitude));
 end if;
 update public.service_requests set status='completed',updated_at=now() where id=v_request and status in ('open','in_progress');
 perform private.queue_maaref_notification(v_requester,'delivery_handoff_completed:'||p_assignment_id::text,'delivery_handoff',
  'تم تسليم طلبك بنجاح','تم تأكيد التسليم باسم '||trim(p_recipient_name)||' وتوثيق الموقع والوقت. شكرًا لاستخدامك معارف.',
  'customer.html?rate_delivery='||p_assignment_id::text||'&source='||p_source,
  jsonb_build_object('request_id',v_request,'assignment_id',p_assignment_id,'proof_id',v_proof,'recipient_name',trim(p_recipient_name)));
 return jsonb_build_object('status','delivered','proof_id',v_proof,'verified_at',now());
end
$function$;

 and (
   exists (
     select 1 from public.delivery_courier_assignments a
     where a.id::text=(storage.foldername(name))[2] and a.courier_user_id=(select auth.uid())
   )
   or exists (
     select 1 from public.platform_delivery_assignments a
     where a.id::text=(storage.foldername(name))[2] and a.courier_user_id=(select auth.uid())
   )
 )
);

drop policy if exists courier_handoff_proofs_read on storage.objects;
create policy courier_handoff_proofs_read on storage.objects
for select to authenticated
using (
 bucket_id='courier-handoff-proofs'
 and (
   (storage.foldername(name))[1]=(select auth.uid())::text
   or private.can_view_courier_handoff_photo(name)
 )
);

drop policy if exists courier_handoff_proofs_delete on storage.objects;
create policy courier_handoff_proofs_delete on storage.objects
for delete to authenticated
using (bucket_id='courier-handoff-proofs' and (storage.foldername(name))[1]=(select auth.uid())::text);

create or replace function public.submit_delivery_handoff_proof(
 p_assignment_id uuid,p_source text,p_recipient_name text,p_confirmation_code text,
 p_latitude double precision,p_longitude double precision,p_photo_url text default null,
 p_signature_text text default null,p_note text default null
) returns jsonb
language plpgsql security definer
set search_path to 'public','auth','private','extensions','storage','pg_temp'
as $function$
declare
 v_request uuid;v_courier uuid;v_status text;v_requester uuid;
 v_code public.delivery_handoff_codes%rowtype;v_proof uuid;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if length(trim(coalesce(p_recipient_name,'')))<2 then raise exception 'أدخل اسم مستلم الطرد'; end if;
 if p_confirmation_code !~ '^[0-9]{6}$' then raise exception 'رمز التسليم يجب أن يتكون من 6 أرقام'; end if;
 if p_latitude is null or p_longitude is null or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then raise exception 'يجب تفعيل الموقع لتوثيق التسليم'; end if;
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
 if p_photo_url is not null and (
   p_photo_url !~ ('^'||auth.uid()::text||'/'||p_assignment_id::text||'/[A-Za-z0-9._-]+$')
   or not exists(select 1 from storage.objects where bucket_id='courier-handoff-proofs' and name=p_photo_url)
 ) then raise exception 'صورة الإثبات غير موجودة أو لا تخص هذه المهمة'; end if;
 select created_by into v_requester from public.service_requests where id=v_request and request_type='delivery';
 select * into v_code from public.delivery_handoff_codes
 where assignment_source=p_source and assignment_id=p_assignment_id and courier_user_id=auth.uid() for update;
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
  p_photo_url,left(coalesce(p_signature_text,''),3000),left(coalesce(p_note,''),1000),p_latitude,p_longitude
 ) returning id into v_proof;
 update public.delivery_handoff_codes set used_at=now(),updated_at=now() where id=v_code.id;
 if p_source='company' then
  update public.delivery_courier_assignments set status='delivered',delivered_at=now(),updated_at=now() where id=p_assignment_id;
  insert into public.delivery_assignment_events(assignment_id,actor_user_id,event_type,event_details)
  values(p_assignment_id,auth.uid(),'delivered',jsonb_build_object('handoff_proof_id',v_proof,'recipient_name',trim(p_recipient_name),'latitude',p_latitude,'longitude',p_longitude));
 else
  update public.platform_delivery_assignments set status='delivered',delivered_at=now(),updated_at=now() where id=p_assignment_id;
  insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type,details)
  values(p_assignment_id,auth.uid(),'delivered',jsonb_build_object('handoff_proof_id',v_proof,'recipient_name',trim(p_recipient_name),'latitude',p_latitude,'longitude',p_longitude));
 end if;
 update public.service_requests set status='completed',updated_at=now() where id=v_request and status in ('open','in_progress');
 perform private.queue_maaref_notification(v_requester,'delivery_handoff_completed:'||p_assignment_id::text,'delivery_handoff',
  'تم تسليم طلبك بنجاح','تم تأكيد التسليم باسم '||trim(p_recipient_name)||' وتوثيق الموقع والوقت. شكرًا لاستخدامك معارف.',
  'customer.html',jsonb_build_object('request_id',v_request,'assignment_id',p_assignment_id,'proof_id',v_proof,'recipient_name',trim(p_recipient_name)));
 return jsonb_build_object('status','delivered','proof_id',v_proof,'verified_at',now());
end
$function$;
