-- Notify platform administrators whenever a courier replies in an existing support thread.
create or replace function public.reply_courier_support_ticket(p_ticket_id uuid,p_body text)
returns uuid
language plpgsql security definer set search_path=''
as $$
declare v_message uuid; v_admin uuid; v_subject text;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if char_length(trim(coalesce(p_body,''))) not between 1 and 3000 then raise exception 'اكتب رسالة من 1 إلى 3000 حرف'; end if;
 select t.subject into v_subject
 from public.courier_support_tickets t
 where t.id=p_ticket_id and t.courier_user_id=auth.uid()
 for update;
 if v_subject is null then
  raise exception 'لا تملك صلاحية الرد على هذا الطلب' using errcode='42501';
 end if;
 insert into public.courier_support_messages(ticket_id,sender_user_id,sender_role,body)
 values(p_ticket_id,auth.uid(),'courier',trim(p_body)) returning id into v_message;
 update public.courier_support_tickets
 set status='open',updated_at=now(),closed_at=null
 where id=p_ticket_id;
 for v_admin in select user_id from public.platform_admins loop
  perform private.queue_maaref_notification(
   v_admin,
   'courier_support_message:'||p_ticket_id::text||':'||v_message::text||':'||v_admin::text,
   'courier_support',
   'رسالة جديدة من مندوب',
   'وصل رد جديد بخصوص: '||left(v_subject,140),
   'admin.html#couriers',
   jsonb_build_object('ticket_id',p_ticket_id,'courier_user_id',auth.uid(),'message_id',v_message)
  );
 end loop;
 return v_message;
end;
$$;
revoke all on function public.reply_courier_support_ticket(uuid,text) from public,anon;
grant execute on function public.reply_courier_support_ticket(uuid,text) to authenticated;
