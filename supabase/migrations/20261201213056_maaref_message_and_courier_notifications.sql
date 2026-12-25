create or replace function private.notify_maaref_chat_message()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v record; v_path text;
begin
 for v in
  select distinct cp.user_id,cp.participant_role
  from public.maaref_conversation_participants cp
  where cp.conversation_id=new.conversation_id and cp.user_id is not null and cp.user_id<>new.sender_user_id
  union
  select distinct m.user_id,cp.participant_role
  from public.maaref_conversation_participants cp
  join public.memberships m on m.organization_id=cp.organization_id
  where cp.conversation_id=new.conversation_id and cp.organization_id is not null and m.user_id<>new.sender_user_id
 loop
  v_path:=case
   when lower(coalesce(v.participant_role,'')) like '%courier%' then 'courier.html'
   when lower(coalesce(v.participant_role,'')) in ('provider','company','restaurant','delivery_company') then 'provider.html'
   else 'customer.html' end;
  perform private.queue_maaref_notification(v.user_id,'chat-message:'||new.id::text,'message',
   'رسالة جديدة في محادثات معارف','وصلتك رسالة جديدة. افتح المحادثة لمراجعتها.',v_path,
   jsonb_build_object('conversation_id',new.conversation_id,'message_id',new.id));
 end loop;
 return new;
end; $$;
revoke all on function private.notify_maaref_chat_message() from public,anon,authenticated;
drop trigger if exists maaref_notify_chat_message_after_insert on public.maaref_chat_messages;
create trigger maaref_notify_chat_message_after_insert after insert on public.maaref_chat_messages
for each row execute function private.notify_maaref_chat_message();

create or replace function private.notify_maaref_negotiation_message()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v record; v_path text;
begin
 if new.sender_type not in ('customer','provider') or new.audience='internal' then return new; end if;
 for v in
  select distinct m.user_id,'provider'::text as side
  from public.negotiation_sessions s join public.memberships m on m.organization_id=s.provider_organization_id
  where s.id=new.session_id and new.sender_type='customer' and new.audience in ('both','provider_only') and m.user_id<>coalesce(new.sender_user_id,'00000000-0000-0000-0000-000000000000')
  union
  select distinct m.user_id,'customer'::text as side
  from public.negotiation_sessions s join public.memberships m on m.organization_id=s.customer_organization_id
  where s.id=new.session_id and new.sender_type='provider' and new.audience in ('both','customer_only') and m.user_id<>coalesce(new.sender_user_id,'00000000-0000-0000-0000-000000000000')
 loop
  v_path:=case when v.side='provider' then 'provider.html' else 'customer.html' end;
  perform private.queue_maaref_notification(v.user_id,'negotiation-message:'||new.id::text,'message',
   'رسالة جديدة في التفاوض','وصلتك رسالة جديدة في التفاوض على طلب. افتح معارف لمراجعتها.',v_path,
   jsonb_build_object('session_id',new.session_id,'message_id',new.id));
 end loop;
 return new;
end; $$;
revoke all on function private.notify_maaref_negotiation_message() from public,anon,authenticated;
drop trigger if exists maaref_notify_negotiation_message_after_insert on public.negotiation_messages;
create trigger maaref_notify_negotiation_message_after_insert after insert on public.negotiation_messages
for each row execute function private.notify_maaref_negotiation_message();

create or replace function private.notify_maaref_courier_assignment()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_request record; v_user_id uuid; v_label text;
begin
 select r.title,r.city,r.created_by into v_request from public.service_requests r where r.id=new.delivery_request_id;
 if tg_op='INSERT' then
  perform private.queue_maaref_notification(new.courier_user_id,'courier-assignment:'||new.id::text,'delivery',
   'لديك مهمة توصيل جديدة',
   left(coalesce(v_request.title,'مهمة توصيل')||case when v_request.city is not null then ' · '||v_request.city else '' end,220),
   'courier.html',jsonb_build_object('assignment_id',new.id,'request_id',new.delivery_request_id));
  return new;
 end if;
 if new.status is not distinct from old.status then return new; end if;
 if new.status not in ('accepted','declined','picked_up','heading_to_customer','delivered','failed') then return new; end if;
 v_label:=case new.status
  when 'accepted' then 'المندوب قبل مهمة التوصيل'
  when 'declined' then 'المندوب اعتذر عن مهمة التوصيل'
  when 'picked_up' then 'تم استلام الطلب من نقطة الاستلام'
  when 'heading_to_customer' then 'المندوب في طريقه إلى العميل'
  when 'delivered' then 'تم تسليم الطلب'
  else 'تعذر إكمال مهمة التوصيل' end;
 for v_user_id in select distinct m.user_id from public.memberships m
  where m.organization_id=new.provider_organization_id and m.user_id<>new.courier_user_id
 loop
  perform private.queue_maaref_notification(v_user_id,'courier-status:'||new.id::text||':'||new.status,'delivery',
   v_label,left(coalesce(v_request.title,'مهمة توصيل')||case when v_request.city is not null then ' · '||v_request.city else '' end,220),
   'provider.html',jsonb_build_object('assignment_id',new.id,'request_id',new.delivery_request_id,'status',new.status));
 end loop;
 if new.status in ('delivered','failed') and v_request.created_by is not null then
  perform private.queue_maaref_notification(v_request.created_by,'courier-customer-status:'||new.id::text||':'||new.status,'delivery',
   v_label,'تم تحديث حالة التوصيل. افتح معارف لمراجعة التفاصيل.','customer.html',
   jsonb_build_object('assignment_id',new.id,'request_id',new.delivery_request_id,'status',new.status));
 end if;
 return new;
end; $$;
revoke all on function private.notify_maaref_courier_assignment() from public,anon,authenticated;
drop trigger if exists maaref_notify_courier_assignment_after_insert on public.delivery_courier_assignments;
create trigger maaref_notify_courier_assignment_after_insert after insert on public.delivery_courier_assignments
for each row execute function private.notify_maaref_courier_assignment();
drop trigger if exists maaref_notify_courier_assignment_after_update on public.delivery_courier_assignments;
create trigger maaref_notify_courier_assignment_after_update after update of status on public.delivery_courier_assignments
for each row execute function private.notify_maaref_courier_assignment();