
create table if not exists public.bus_support_threads (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null references auth.users(id) on delete cascade,
 trip_id uuid references public.bus_trips(id) on delete set null,
 booking_id uuid references public.bus_bookings(id) on delete set null,
 category text not null check(category in ('booking','driver','fare','route','safety','technical','other')),
 subject text not null check(char_length(trim(subject)) between 4 and 120),
 status text not null default 'open' check(status in ('open','in_progress','waiting_user','resolved','closed')),
 priority text not null default 'normal' check(priority in ('normal','high','urgent')),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 closed_at timestamptz
);
create index if not exists bus_support_threads_user_updated_idx on public.bus_support_threads(user_id,updated_at desc);
create index if not exists bus_support_threads_status_updated_idx on public.bus_support_threads(status,updated_at desc);
create table if not exists public.bus_support_messages (
 id uuid primary key default gen_random_uuid(),
 thread_id uuid not null references public.bus_support_threads(id) on delete cascade,
 sender_user_id uuid not null references auth.users(id) on delete restrict,
 sender_role text not null check(sender_role in ('user','admin')),
 body text not null check(char_length(trim(body)) between 1 and 3000),
 created_at timestamptz not null default now()
);
create index if not exists bus_support_messages_thread_created_idx on public.bus_support_messages(thread_id,created_at);
alter table public.bus_support_threads enable row level security;
alter table public.bus_support_messages enable row level security;
revoke all on public.bus_support_threads,public.bus_support_messages from public,anon,authenticated;

create or replace function public.create_bus_support_thread(
 p_category text,p_subject text,p_message text,p_trip_id uuid default null,p_booking_id uuid default null
) returns uuid language plpgsql security definer set search_path='' as $$
declare v_id uuid; v_admin uuid; v_trip public.bus_trips;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if p_category not in ('booking','driver','fare','route','safety','technical','other') then raise exception 'تصنيف الدعم غير صحيح'; end if;
 if char_length(trim(coalesce(p_subject,''))) not between 4 and 120 then raise exception 'اكتب عنوانًا من 4 إلى 120 حرفًا'; end if;
 if char_length(trim(coalesce(p_message,''))) not between 5 and 3000 then raise exception 'اكتب تفاصيل من 5 إلى 3000 حرف'; end if;
 if p_trip_id is not null then
  select * into v_trip from public.bus_trips where id=p_trip_id;
  if not found then raise exception 'الرحلة غير موجودة'; end if;
  if v_trip.driver_id<>auth.uid() and not exists(select 1 from public.bus_bookings b where b.trip_id=p_trip_id and b.customer_id=auth.uid()) then
   raise exception 'لا تملك صلاحية فتح دعم لهذه الرحلة' using errcode='42501';
  end if;
 end if;
 if p_booking_id is not null and not exists(select 1 from public.bus_bookings b where b.id=p_booking_id and (b.customer_id=auth.uid() or exists(select 1 from public.bus_trips t where t.id=b.trip_id and t.driver_id=auth.uid()))) then
  raise exception 'الحجز غير مرتبط بحسابك' using errcode='42501';
 end if;
 insert into public.bus_support_threads(user_id,trip_id,booking_id,category,subject)
 values(auth.uid(),p_trip_id,p_booking_id,p_category,trim(p_subject)) returning id into v_id;
 insert into public.bus_support_messages(thread_id,sender_user_id,sender_role,body)
 values(v_id,auth.uid(),'user',trim(p_message));
 for v_admin in select user_id from public.platform_admins loop
  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  values(v_admin,'bus_support_new:'||v_id::text||':'||v_admin::text,'system','محادثة دعم جديدة في باص معارف',left(trim(p_subject)||' — '||trim(p_message),220),'./bus-admin.html#support',jsonb_build_object('thread_id',v_id,'user_id',auth.uid()));
 end loop;
 return v_id;
end; $$;

create or replace function public.list_my_bus_support_threads()
returns table(thread_id uuid,category text,subject text,status text,trip_id uuid,booking_id uuid,created_at timestamptz,updated_at timestamptz,last_message text,last_sender_role text)
language sql stable security definer set search_path='' as $$
 select t.id,t.category,t.subject,t.status,t.trip_id,t.booking_id,t.created_at,t.updated_at,
  (select m.body from public.bus_support_messages m where m.thread_id=t.id order by m.created_at desc limit 1),
  (select m.sender_role from public.bus_support_messages m where m.thread_id=t.id order by m.created_at desc limit 1)
 from public.bus_support_threads t where t.user_id=(select auth.uid())
 order by t.updated_at desc limit 50;
$$;

create or replace function public.list_bus_support_messages(p_thread_id uuid)
returns table(message_id uuid,sender_role text,body text,created_at timestamptz)
language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not exists(select 1 from public.bus_support_threads t where t.id=p_thread_id and (t.user_id=auth.uid() or private.is_platform_admin())) then
  raise exception 'لا تملك صلاحية عرض هذه المحادثة' using errcode='42501';
 end if;
 return query select m.id,m.sender_role,m.body,m.created_at from public.bus_support_messages m where m.thread_id=p_thread_id order by m.created_at;
end; $$;

create or replace function public.reply_bus_support_thread(p_thread_id uuid,p_body text)
returns uuid language plpgsql security definer set search_path='' as $$
declare v_message uuid;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if char_length(trim(coalesce(p_body,''))) not between 1 and 3000 then raise exception 'اكتب رسالة من 1 إلى 3000 حرف'; end if;
 if not exists(select 1 from public.bus_support_threads t where t.id=p_thread_id and t.user_id=auth.uid()) then
  raise exception 'لا تملك صلاحية الرد على هذه المحادثة' using errcode='42501';
 end if;
 insert into public.bus_support_messages(thread_id,sender_user_id,sender_role,body)
 values(p_thread_id,auth.uid(),'user',trim(p_body)) returning id into v_message;
 update public.bus_support_threads set status='open',updated_at=now(),closed_at=null where id=p_thread_id;
 return v_message;
end; $$;

create or replace function public.admin_list_bus_support_threads(p_status text default null)
returns table(thread_id uuid,user_id uuid,user_email text,category text,subject text,status text,priority text,trip_id uuid,booking_id uuid,created_at timestamptz,updated_at timestamptz,last_message text,last_sender_role text)
language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not private.is_platform_admin() then raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501'; end if;
 return query select t.id,t.user_id,u.email::text,t.category,t.subject,t.status,t.priority,t.trip_id,t.booking_id,t.created_at,t.updated_at,
  (select m.body from public.bus_support_messages m where m.thread_id=t.id order by m.created_at desc limit 1),
  (select m.sender_role from public.bus_support_messages m where m.thread_id=t.id order by m.created_at desc limit 1)
 from public.bus_support_threads t join auth.users u on u.id=t.user_id
 where p_status is null or t.status=p_status
 order by case t.priority when 'urgent' then 0 when 'high' then 1 else 2 end,t.updated_at desc limit 200;
end; $$;

create or replace function public.admin_reply_bus_support_thread(p_thread_id uuid,p_body text,p_status text default 'in_progress')
returns uuid language plpgsql security definer set search_path='' as $$
declare v_user uuid;v_message uuid;
begin
 if auth.uid() is null or not private.is_platform_admin() then raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501'; end if;
 if char_length(trim(coalesce(p_body,''))) not between 1 and 3000 then raise exception 'اكتب ردًا من 1 إلى 3000 حرف'; end if;
 if p_status not in ('in_progress','waiting_user','resolved','closed') then raise exception 'حالة المحادثة غير صالحة'; end if;
 select user_id into v_user from public.bus_support_threads where id=p_thread_id for update;
 if v_user is null then raise exception 'محادثة الدعم غير موجودة'; end if;
 insert into public.bus_support_messages(thread_id,sender_user_id,sender_role,body)
 values(p_thread_id,auth.uid(),'admin',trim(p_body)) returning id into v_message;
 update public.bus_support_threads set status=p_status,updated_at=now(),closed_at=case when p_status in ('resolved','closed') then now() else null end where id=p_thread_id;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(v_user,'bus_support_reply:'||p_thread_id::text||':'||v_message::text,'system','رد جديد من دعم باص معارف',left(trim(p_body),180),'./bus.html#support',jsonb_build_object('thread_id',p_thread_id));
 return v_message;
end; $$;

revoke all on function public.create_bus_support_thread(text,text,text,uuid,uuid) from public,anon;
revoke all on function public.list_my_bus_support_threads() from public,anon;
revoke all on function public.list_bus_support_messages(uuid) from public,anon;
revoke all on function public.reply_bus_support_thread(uuid,text) from public,anon;
revoke all on function public.admin_list_bus_support_threads(text) from public,anon;
revoke all on function public.admin_reply_bus_support_thread(uuid,text,text) from public,anon;
grant execute on function public.create_bus_support_thread(text,text,text,uuid,uuid) to authenticated;
grant execute on function public.list_my_bus_support_threads() to authenticated;
grant execute on function public.list_bus_support_messages(uuid) to authenticated;
grant execute on function public.reply_bus_support_thread(uuid,text) to authenticated;
grant execute on function public.admin_list_bus_support_threads(text) to authenticated;
grant execute on function public.admin_reply_bus_support_thread(uuid,text,text) to authenticated;
