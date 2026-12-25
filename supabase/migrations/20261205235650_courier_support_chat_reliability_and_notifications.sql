-- Keep courier support chat available even if notification delivery is temporarily unavailable.
create or replace function public.create_courier_support_ticket(
 p_source text,p_organization_id uuid,p_category text,p_subject text,p_message text
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare v_ticket uuid; v_org uuid; v_admin uuid;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if p_source not in ('company','platform') then raise exception 'نوع المندوب غير صالح'; end if;
 if p_category not in ('payment','task','account','safety','technical','other') then raise exception 'تصنيف الطلب غير صالح'; end if;
 if char_length(trim(coalesce(p_subject,''))) not between 4 and 120 then raise exception 'اكتب عنوانًا من 4 إلى 120 حرفًا'; end if;
 if char_length(trim(coalesce(p_message,''))) not between 5 and 3000 then raise exception 'اكتب تفاصيل من 5 إلى 3000 حرف'; end if;
 if p_source='company' then
  select m.organization_id into v_org
  from public.memberships m join public.organizations o on o.id=m.organization_id
  where m.user_id=auth.uid() and m.organization_id=p_organization_id and o.account_type='delivery_company'
  limit 1;
  if v_org is null then raise exception 'لا توجد عضوية فعالة في شركة التوصيل المحددة' using errcode='42501'; end if;
 else
  if not exists(select 1 from public.platform_courier_profiles p where p.user_id=auth.uid()) then
   raise exception 'ملف المندوب الحر غير موجود أو غير مرتبط بحسابك' using errcode='42501';
  end if;
 end if;
 insert into public.courier_support_tickets(courier_user_id,courier_source,organization_id,category,subject)
 values(auth.uid(),p_source,v_org,p_category,trim(p_subject)) returning id into v_ticket;
 insert into public.courier_support_messages(ticket_id,sender_user_id,sender_role,body)
 values(v_ticket,auth.uid(),'courier',trim(p_message));
 -- Notifications are best-effort; they must never roll back a support ticket or message.
 begin
  for v_admin in select user_id from public.platform_admins loop
   perform private.queue_maaref_notification(v_admin,'courier_support_new:'||v_ticket::text||':'||v_admin::text,'courier_support',
    'طلب دعم جديد من مندوب','وصل طلب دعم جديد إلى مركز إدارة المناديب. افتح لوحة الإدارة لمراجعته.',
    'admin.html#couriers',jsonb_build_object('ticket_id',v_ticket,'courier_user_id',auth.uid()));
  end loop;
 exception when others then
  raise warning 'Courier support notification enqueue failed for ticket %: %',v_ticket,sqlerrm;
 end;
 return v_ticket;
end;
$$;
revoke all on function public.create_courier_support_ticket(text,uuid,text,text,text) from public,anon;
grant execute on function public.create_courier_support_ticket(text,uuid,text,text,text) to authenticated;

create or replace function public.reply_courier_support_ticket(p_ticket_id uuid,p_body text)
returns uuid
language plpgsql security definer set search_path=''
as $$
declare v_message uuid; v_admin uuid; v_subject text;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if char_length(trim(coalesce(p_body,''))) not between 1 and 3000 then raise exception 'اكتب رسالة من 1 إلى 3000 حرف'; end if;
 select t.subject into v_subject from public.courier_support_tickets t
 where t.id=p_ticket_id and t.courier_user_id=auth.uid() for update;
 if v_subject is null then raise exception 'لا تملك صلاحية الرد على هذا الطلب' using errcode='42501'; end if;
 insert into public.courier_support_messages(ticket_id,sender_user_id,sender_role,body)
 values(p_ticket_id,auth.uid(),'courier',trim(p_body)) returning id into v_message;
 update public.courier_support_tickets set status='open',updated_at=now(),closed_at=null where id=p_ticket_id;
 begin
  for v_admin in select user_id from public.platform_admins loop
   perform private.queue_maaref_notification(v_admin,
    'courier_support_message:'||p_ticket_id::text||':'||v_message::text||':'||v_admin::text,
    'courier_support','رسالة جديدة من مندوب','وصل رد جديد بخصوص: '||left(v_subject,140),
    'admin.html#couriers',jsonb_build_object('ticket_id',p_ticket_id,'courier_user_id',auth.uid(),'message_id',v_message));
  end loop;
 exception when others then
  raise warning 'Courier support reply notification enqueue failed for ticket %: %',p_ticket_id,sqlerrm;
 end;
 return v_message;
end;
$$;
revoke all on function public.reply_courier_support_ticket(uuid,text) from public,anon;
grant execute on function public.reply_courier_support_ticket(uuid,text) to authenticated;
