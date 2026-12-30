-- Courier support inbox: secure, threaded support for company and independent couriers.
create table if not exists public.courier_support_tickets (
 id uuid primary key default gen_random_uuid(),
 courier_user_id uuid not null references auth.users(id) on delete cascade,
 courier_source text not null check (courier_source in ('company','platform')),
 organization_id uuid references public.organizations(id) on delete set null,
 category text not null check (category in ('payment','task','account','safety','technical','other')),
 subject text not null check (char_length(trim(subject)) between 4 and 120),
 status text not null default 'open' check (status in ('open','in_progress','waiting_courier','resolved','closed')),
 priority text not null default 'normal' check (priority in ('low','normal','high','urgent')),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 closed_at timestamptz
);
create index if not exists courier_support_tickets_user_updated_idx on public.courier_support_tickets(courier_user_id,updated_at desc);
create index if not exists courier_support_tickets_status_updated_idx on public.courier_support_tickets(status,updated_at desc);

create table if not exists public.courier_support_messages (
 id uuid primary key default gen_random_uuid(),
 ticket_id uuid not null references public.courier_support_tickets(id) on delete cascade,
 sender_user_id uuid not null references auth.users(id) on delete restrict,
 sender_role text not null check (sender_role in ('courier','admin')),
 body text not null check (char_length(trim(body)) between 1 and 3000),
 created_at timestamptz not null default now()
);
create index if not exists courier_support_messages_ticket_created_idx on public.courier_support_messages(ticket_id,created_at);

alter table public.courier_support_tickets enable row level security;
alter table public.courier_support_messages enable row level security;
revoke all on public.courier_support_tickets,public.courier_support_messages from anon,authenticated;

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
   raise exception 'لا يوجد ملف مندوب حر مرتبط بحسابك' using errcode='42501';
  end if;
 end if;
 insert into public.courier_support_tickets(courier_user_id,courier_source,organization_id,category,subject)
 values(auth.uid(),p_source,v_org,p_category,trim(p_subject)) returning id into v_ticket;
 insert into public.courier_support_messages(ticket_id,sender_user_id,sender_role,body)
 values(v_ticket,auth.uid(),'courier',trim(p_message));
 for v_admin in select user_id from public.platform_admins loop
  perform private.queue_maaref_notification(v_admin,'courier_support_new:'||v_ticket::text||':'||v_admin::text,'courier_support',
   'طلب دعم جديد من مندوب','وصل طلب دعم جديد إلى مركز إدارة المناديب. افتح لوحة الإدارة لمراجعته.',
   'admin.html#couriers',jsonb_build_object('ticket_id',v_ticket,'courier_user_id',auth.uid()));
 end loop;
 return v_ticket;
end;
$$;

create or replace function public.list_my_courier_support_tickets()
returns table(ticket_id uuid,courier_source text,organization_id uuid,category text,subject text,status text,priority text,created_at timestamptz,updated_at timestamptz,last_message text,last_sender_role text)
language sql stable security definer set search_path=''
as $$
 select t.id,t.courier_source,t.organization_id,t.category,t.subject,t.status,t.priority,t.created_at,t.updated_at,
  (select m.body from public.courier_support_messages m where m.ticket_id=t.id order by m.created_at desc limit 1),
  (select m.sender_role from public.courier_support_messages m where m.ticket_id=t.id order by m.created_at desc limit 1)
 from public.courier_support_tickets t
 where t.courier_user_id=(select auth.uid())
 order by t.updated_at desc limit 50;
$$;

create or replace function public.list_courier_support_messages(p_ticket_id uuid)
returns table(message_id uuid,sender_role text,body text,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(
  select 1 from public.courier_support_tickets t
  where t.id=p_ticket_id and (t.courier_user_id=auth.uid() or private.is_platform_admin())
 ) then raise exception 'لا تملك صلاحية عرض هذه المحادثة' using errcode='42501'; end if;
 return query select m.id,m.sender_role,m.body,m.created_at
 from public.courier_support_messages m where m.ticket_id=p_ticket_id order by m.created_at;
end;
$$;

create or replace function public.reply_courier_support_ticket(p_ticket_id uuid,p_body text)
returns uuid
language plpgsql security definer set search_path=''
as $$
declare v_message uuid;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if char_length(trim(coalesce(p_body,''))) not between 1 and 3000 then raise exception 'اكتب رسالة من 1 إلى 3000 حرف'; end if;
 if not exists(select 1 from public.courier_support_tickets t where t.id=p_ticket_id and t.courier_user_id=auth.uid()) then
  raise exception 'لا تملك صلاحية الرد على هذا الطلب' using errcode='42501';
 end if;
 insert into public.courier_support_messages(ticket_id,sender_user_id,sender_role,body)
 values(p_ticket_id,auth.uid(),'courier',trim(p_body)) returning id into v_message;
 update public.courier_support_tickets set status='open',updated_at=now(),closed_at=null where id=p_ticket_id;
 return v_message;
end;
$$;

create or replace function public.admin_list_courier_support_tickets(p_status text default null)
returns table(ticket_id uuid,courier_user_id uuid,courier_email text,courier_source text,organization_name text,category text,subject text,status text,priority text,created_at timestamptz,updated_at timestamptz,last_message text,last_sender_role text)
language plpgsql stable security definer set search_path=''
as $$
begin
 if auth.uid() is null or not private.is_platform_admin() then raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501'; end if;
 return query
 select t.id,t.courier_user_id,u.email::text,t.courier_source,o.name,t.category,t.subject,t.status,t.priority,t.created_at,t.updated_at,
  (select m.body from public.courier_support_messages m where m.ticket_id=t.id order by m.created_at desc limit 1),
  (select m.sender_role from public.courier_support_messages m where m.ticket_id=t.id order by m.created_at desc limit 1)
 from public.courier_support_tickets t
 join auth.users u on u.id=t.courier_user_id
 left join public.organizations o on o.id=t.organization_id
 where p_status is null or t.status=p_status
 order by case t.priority when 'urgent' then 0 when 'high' then 1 else 2 end,t.updated_at desc
 limit 200;
end;
$$;

create or replace function public.admin_reply_courier_support_ticket(
 p_ticket_id uuid,p_body text,p_status text default 'in_progress'
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare v_user uuid;v_message uuid;
begin
 if auth.uid() is null or not private.is_platform_admin() then raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501'; end if;
 if char_length(trim(coalesce(p_body,''))) not between 1 and 3000 then raise exception 'اكتب ردًا من 1 إلى 3000 حرف'; end if;
 if p_status not in ('in_progress','waiting_courier','resolved','closed') then raise exception 'حالة الطلب غير صالحة'; end if;
 select courier_user_id into v_user from public.courier_support_tickets where id=p_ticket_id for update;
 if v_user is null then raise exception 'طلب الدعم غير موجود'; end if;
 insert into public.courier_support_messages(ticket_id,sender_user_id,sender_role,body)
 values(p_ticket_id,auth.uid(),'admin',trim(p_body)) returning id into v_message;
 update public.courier_support_tickets set status=p_status,updated_at=now(),closed_at=case when p_status in ('resolved','closed') then now() else null end where id=p_ticket_id;
 perform private.queue_maaref_notification(v_user,'courier_support_reply:'||p_ticket_id::text||':'||v_message::text,'courier_support',
  'رد جديد من دعم معارف','تم الرد على طلب الدعم: '||left(trim(p_body),180),'courier.html',jsonb_build_object('ticket_id',p_ticket_id));
 return v_message;
end;
$$;

revoke all on function public.create_courier_support_ticket(text,uuid,text,text,text) from public,anon;
revoke all on function public.list_my_courier_support_tickets() from public,anon;
revoke all on function public.list_courier_support_messages(uuid) from public,anon;
revoke all on function public.reply_courier_support_ticket(uuid,text) from public,anon;
revoke all on function public.admin_list_courier_support_tickets(text) from public,anon;
revoke all on function public.admin_reply_courier_support_ticket(uuid,text,text) from public,anon;
grant execute on function public.create_courier_support_ticket(text,uuid,text,text,text) to authenticated;
grant execute on function public.list_my_courier_support_tickets() to authenticated;
grant execute on function public.list_courier_support_messages(uuid) to authenticated;
grant execute on function public.reply_courier_support_ticket(uuid,text) to authenticated;
grant execute on function public.admin_list_courier_support_tickets(text) to authenticated;
grant execute on function public.admin_reply_courier_support_ticket(uuid,text,text) to authenticated;
