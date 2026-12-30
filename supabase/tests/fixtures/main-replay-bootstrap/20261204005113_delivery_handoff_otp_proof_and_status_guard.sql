
create table if not exists public.delivery_handoff_codes (
 id uuid primary key default gen_random_uuid(),
 assignment_source text not null check(assignment_source in ('company','platform')),
 assignment_id uuid not null,
 delivery_request_id uuid not null references public.service_requests(id) on delete cascade,
 courier_user_id uuid not null references auth.users(id),
 requester_user_id uuid not null references auth.users(id),
 code_hash text not null,
 sent_at timestamptz not null default now(),
 expires_at timestamptz not null,
 used_at timestamptz,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(assignment_source,assignment_id)
);
create table if not exists public.delivery_handoff_proofs (
 id uuid primary key default gen_random_uuid(),
 assignment_source text not null check(assignment_source in ('company','platform')),
 assignment_id uuid not null,
 delivery_request_id uuid not null references public.service_requests(id) on delete cascade,
 courier_user_id uuid not null references auth.users(id),
 requester_user_id uuid not null references auth.users(id),
 recipient_name text not null,
 proof_photo_url text,
 signature_text text,
 note text not null default '',
 latitude double precision not null check(latitude between -90 and 90),
 longitude double precision not null check(longitude between -180 and 180),
 verified_at timestamptz not null default now(),
 created_at timestamptz not null default now(),
 unique(assignment_source,assignment_id)
);
create index if not exists delivery_handoff_codes_request_idx on public.delivery_handoff_codes(delivery_request_id,expires_at);
create index if not exists delivery_handoff_proofs_request_idx on public.delivery_handoff_proofs(delivery_request_id,verified_at desc);
alter table public.delivery_handoff_codes enable row level security;
alter table public.delivery_handoff_proofs enable row level security;
drop policy if exists delivery_handoff_proofs_participant_read on public.delivery_handoff_proofs;
create policy delivery_handoff_proofs_participant_read on public.delivery_handoff_proofs for select to authenticated using (requester_user_id=auth.uid() or courier_user_id=auth.uid());
revoke all on public.delivery_handoff_codes,public.delivery_handoff_proofs from anon,authenticated;
grant select on public.delivery_handoff_proofs to authenticated;

create or replace function public.request_delivery_handoff_code(p_assignment_id uuid,p_source text)
returns jsonb language plpgsql security definer set search_path=public,auth,private,extensions,pg_temp as $$
declare v_request uuid;v_courier uuid;v_status text;v_requester uuid;v_bytes bytea;v_rand bigint;v_code text;v_hash text;v_expiry timestamptz;v_old public.delivery_handoff_codes%rowtype;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if p_source='company' then
  select delivery_request_id,courier_user_id,status into v_request,v_courier,v_status from public.delivery_courier_assignments where id=p_assignment_id for update;
 elsif p_source='platform' then
  select delivery_request_id,courier_user_id,status into v_request,v_courier,v_status from public.platform_delivery_assignments where id=p_assignment_id for update;
 else raise exception 'مصدر المهمة غير صالح'; end if;
 if v_courier is distinct from auth.uid() or v_status<>'heading_to_customer' then raise exception 'يمكن طلب رمز التسليم بعد الوصول لمرحلة التوجه للمستلم فقط'; end if;
 select created_by into v_requester from public.service_requests where id=v_request and request_type='delivery';
 if v_requester is null then raise exception 'بيانات صاحب الطلب غير متاحة'; end if;
 select * into v_old from public.delivery_handoff_codes where assignment_source=p_source and assignment_id=p_assignment_id for update;
 if found and v_old.used_at is not null then raise exception 'تم استخدام رمز التسليم بالفعل'; end if;
 if found and v_old.sent_at>now()-interval '90 seconds' then raise exception 'تم إرسال الرمز مؤخرًا؛ انتظر قليلًا قبل إعادة الإرسال'; end if;
 v_bytes:=extensions.gen_random_bytes(4);
 v_rand:=('x'||encode(v_bytes,'hex'))::bit(32)::bigint;
 v_code:=lpad((100000+(v_rand%900000))::text,6,'0');
 v_hash:=encode(extensions.digest(v_code,'sha256'),'hex');
 v_expiry:=now()+interval '30 minutes';
 insert into public.delivery_handoff_codes(assignment_source,assignment_id,delivery_request_id,courier_user_id,requester_user_id,code_hash,sent_at,expires_at,used_at)
 values(p_source,p_assignment_id,v_request,auth.uid(),v_requester,v_hash,now(),v_expiry,null)
 on conflict(assignment_source,assignment_id) do update set code_hash=excluded.code_hash,sent_at=now(),expires_at=excluded.expires_at,used_at=null,updated_at=now();
 perform private.queue_maaref_notification(v_requester,'delivery_handoff_code:'||p_source||':'||p_assignment_id::text||':'||to_char(now(),'YYYYMMDDHH24MI'),
  'delivery_handoff','رمز تأكيد تسليم طلبك',
  'رمز تسليم طلبك هو: '||v_code||'. أعطه للمندوب بعد استلام الطرد فقط. الرمز صالح لمدة 30 دقيقة ولا تشاركه قبل استلامك للطلب.',
  'customer.html',jsonb_build_object('request_id',v_request,'assignment_id',p_assignment_id,'expires_at',v_expiry));
 return jsonb_build_object('sent',true,'expires_at',v_expiry,'message','تم إرسال الرمز إلى العميل');
end $$;

create or replace function public.submit_delivery_handoff_proof(
 p_assignment_id uuid,p_source text,p_recipient_name text,p_confirmation_code text,
 p_latitude double precision,p_longitude double precision,p_photo_url text default null,
 p_signature_text text default null,p_note text default null
) returns jsonb language plpgsql security definer set search_path=public,auth,private,extensions,pg_temp as $$
declare v_request uuid;v_courier uuid;v_status text;v_requester uuid;v_code public.delivery_handoff_codes%rowtype;v_proof uuid;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if length(trim(coalesce(p_recipient_name,'')))<2 then raise exception 'أدخل اسم مستلم الطرد'; end if;
 if p_confirmation_code !~ '^[0-9]{6}$' then raise exception 'رمز التسليم يجب أن يتكون من 6 أرقام'; end if;
 if p_latitude is null or p_longitude is null or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then raise exception 'يجب تفعيل الموقع لتوثيق التسليم'; end if;
 if p_photo_url is not null and p_photo_url !~ '^https://[^[:space:]]+$' then raise exception 'رابط صورة الإثبات غير صالح'; end if;
 if p_source='company' then
  select delivery_request_id,courier_user_id,status into v_request,v_courier,v_status from public.delivery_courier_assignments where id=p_assignment_id for update;
 elsif p_source='platform' then
  select delivery_request_id,courier_user_id,status into v_request,v_courier,v_status from public.platform_delivery_assignments where id=p_assignment_id for update;
 else raise exception 'مصدر المهمة غير صالح'; end if;
 if v_courier is distinct from auth.uid() or v_status<>'heading_to_customer' then raise exception 'هذه المهمة ليست في حالة تسمح بتأكيد التسليم'; end if;
 select created_by into v_requester from public.service_requests where id=v_request and request_type='delivery';
 select * into v_code from public.delivery_handoff_codes where assignment_source=p_source and assignment_id=p_assignment_id and courier_user_id=auth.uid() for update;
 if not found or v_code.used_at is not null or v_code.expires_at<=now() then raise exception 'رمز التسليم غير موجود أو منتهي؛ اطلب رمزًا جديدًا من العميل'; end if;
 if v_code.requester_user_id is distinct from v_requester or v_code.code_hash<>encode(extensions.digest(p_confirmation_code,'sha256'),'hex') then raise exception 'رمز التسليم غير صحيح'; end if;
 insert into public.delivery_handoff_proofs(assignment_source,assignment_id,delivery_request_id,courier_user_id,requester_user_id,recipient_name,proof_photo_url,signature_text,note,latitude,longitude)
 values(p_source,p_assignment_id,v_request,auth.uid(),v_requester,trim(p_recipient_name),p_photo_url,left(coalesce(p_signature_text,''),3000),left(coalesce(p_note,''),1000),p_latitude,p_longitude)
 returning id into v_proof;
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
 perform private.queue_maaref_notification(v_requester,'delivery_handoff_completed:'||p_assignment_id::text,'delivery_handoff','تم تسليم طلبك بنجاح',
  'تم تأكيد التسليم باسم '||trim(p_recipient_name)||' وتوثيق الموقع والوقت. شكرًا لاستخدامك معارف.',
  'customer.html',jsonb_build_object('request_id',v_request,'assignment_id',p_assignment_id,'proof_id',v_proof,'recipient_name',trim(p_recipient_name)));
 return jsonb_build_object('status','delivered','proof_id',v_proof,'verified_at',now());
end $$;

create or replace function public.update_delivery_assignment_status(p_assignment_id uuid,p_new_status text)
returns void language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare v_status text;v_courier uuid;
begin
 if p_new_status not in ('heading_to_pickup','picked_up','heading_to_customer','delivered','failed') then raise exception 'Invalid delivery status'; end if;
 select status,courier_user_id into v_status,v_courier from public.delivery_courier_assignments where id=p_assignment_id for update;
 if v_courier is distinct from auth.uid() then raise exception 'Only the assigned courier can update this delivery' using errcode='42501'; end if;
 if p_new_status='delivered' and not exists(select 1 from public.delivery_handoff_proofs p where p.assignment_source='company' and p.assignment_id=p_assignment_id) then raise exception 'يجب تأكيد التسليم برمز العميل وتسجيل إثبات التسليم أولًا'; end if;
 if not ((v_status='accepted' and p_new_status in ('heading_to_pickup','failed')) or (v_status='heading_to_pickup' and p_new_status in ('picked_up','failed')) or (v_status='picked_up' and p_new_status in ('heading_to_customer','failed')) or (v_status='heading_to_customer' and p_new_status in ('delivered','failed'))) then raise exception 'Invalid delivery status transition'; end if;
 update public.delivery_courier_assignments set status=p_new_status,picked_up_at=case when p_new_status='picked_up' then now() else picked_up_at end,delivered_at=case when p_new_status='delivered' then now() else delivered_at end,updated_at=now() where id=p_assignment_id;
 insert into public.delivery_assignment_events(assignment_id,actor_user_id,event_type) values(p_assignment_id,auth.uid(),p_new_status);
end $$;

create or replace function public.update_platform_delivery_status(p_assignment_id uuid,p_next_status text)
returns jsonb language plpgsql security definer set search_path=public,auth,private,pg_temp as $$
declare v_user uuid:=auth.uid();v_a public.platform_delivery_assignments%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select * into v_a from public.platform_delivery_assignments where id=p_assignment_id for update;
 if v_a.id is null or v_a.courier_user_id<>v_user then raise exception 'هذه المهمة ليست مسندة إليك' using errcode='42501'; end if;
 if p_next_status='delivered' and not exists(select 1 from public.delivery_handoff_proofs p where p.assignment_source='platform' and p.assignment_id=p_assignment_id) then raise exception 'يجب تأكيد التسليم برمز العميل وتسجيل إثبات التسليم أولًا'; end if;
 if not ((v_a.status='accepted' and p_next_status='heading_to_pickup') or (v_a.status='heading_to_pickup' and p_next_status='picked_up') or (v_a.status='picked_up' and p_next_status='heading_to_customer') or (v_a.status='heading_to_customer' and p_next_status='delivered') or (v_a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer') and p_next_status='failed')) then raise exception 'تسلسل حالة المهمة غير صحيح'; end if;
 update public.platform_delivery_assignments set status=p_next_status,picked_up_at=case when p_next_status='picked_up' then now() else picked_up_at end,delivered_at=case when p_next_status='delivered' then now() else delivered_at end,updated_at=now() where id=v_a.id;
 insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type) values(v_a.id,v_user,p_next_status);
 if p_next_status='delivered' then
  update public.service_requests set status='completed',updated_at=now() where id=v_a.delivery_request_id and status in ('open','in_progress');
  perform private.queue_maaref_notification((select created_by from public.service_requests where id=v_a.delivery_request_id),'platform-delivery-complete:'||v_a.delivery_request_id::text,'delivery','تم تسليم طلب التوصيل','تم تأكيد تسليم طلبك بواسطة مندوب معارف.','customer.html',jsonb_build_object('request_id',v_a.delivery_request_id,'assignment_id',v_a.id));
 elsif p_next_status='failed' then
  update public.service_requests set status='open',updated_at=now() where id=v_a.delivery_request_id and status='in_progress';
  perform public.dispatch_next_platform_courier(v_a.delivery_request_id);
 end if;
 return jsonb_build_object('state',p_next_status);
end $$;

revoke all on function public.request_delivery_handoff_code(uuid,text) from public,anon;
revoke all on function public.submit_delivery_handoff_proof(uuid,text,text,text,double precision,double precision,text,text,text) from public,anon;
grant execute on function public.request_delivery_handoff_code(uuid,text) to authenticated;
grant execute on function public.submit_delivery_handoff_proof(uuid,text,text,text,double precision,double precision,text,text,text) to authenticated;
revoke all on function public.update_delivery_assignment_status(uuid,text) from public,anon;
revoke all on function public.update_platform_delivery_status(uuid,text) from public,anon;
grant execute on function public.update_delivery_assignment_status(uuid,text) to authenticated;
grant execute on function public.update_platform_delivery_status(uuid,text) to authenticated;
