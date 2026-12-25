
create or replace function public.admin_list_courier_support_tickets(p_status text default null)
returns table(ticket_id uuid,courier_user_id uuid,courier_email text,courier_source text,organization_name text,category text,subject text,status text,priority text,created_at timestamptz,updated_at timestamptz,last_message text,last_sender_role text)
language plpgsql stable security definer set search_path=''
as $function$
begin
 if auth.uid() is null or not public.admin_check_platform_permission('support.read') then
  raise exception 'Support read permission required' using errcode='42501';
 end if;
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
$function$;

create or replace function public.admin_list_courier_support_messages(p_ticket_id uuid)
returns table(message_id uuid,sender_user_id uuid,sender_role text,body text,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $function$
begin
 if auth.uid() is null or not public.admin_check_platform_permission('support.read') then
  raise exception 'Support read permission required' using errcode='42501';
 end if;
 if p_ticket_id is null or not exists(select 1 from public.courier_support_tickets t where t.id=p_ticket_id) then
  raise exception 'Support ticket not found';
 end if;
 return query
 select m.id,m.sender_user_id,m.sender_role,m.body,m.created_at
 from (
  select x.* from public.courier_support_messages x
  where x.ticket_id=p_ticket_id order by x.created_at desc limit 300
 ) m order by m.created_at asc;
end;
$function$;

create or replace function public.admin_reply_courier_support_ticket(p_ticket_id uuid,p_body text,p_status text default 'in_progress')
returns uuid
language plpgsql security definer set search_path=''
as $function$
declare v_user uuid;v_message uuid;
begin
 if auth.uid() is null or not public.admin_check_platform_permission('support.manage') then
  raise exception 'Support manage permission required' using errcode='42501';
 end if;
 if char_length(trim(coalesce(p_body,''))) not between 1 and 3000 then raise exception 'Reply must be 1 to 3000 characters'; end if;
 if p_status not in ('in_progress','waiting_courier','resolved','closed') then raise exception 'Invalid support status'; end if;
 select courier_user_id into v_user from public.courier_support_tickets where id=p_ticket_id for update;
 if v_user is null then raise exception 'Support ticket not found'; end if;
 insert into public.courier_support_messages(ticket_id,sender_user_id,sender_role,body)
 values(p_ticket_id,auth.uid(),'admin',trim(p_body)) returning id into v_message;
 update public.courier_support_tickets set status=p_status,updated_at=now(),
  closed_at=case when p_status in ('resolved','closed') then now() else null end
 where id=p_ticket_id;
 insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
 values(auth.uid(),'courier_support.reply','courier_support_ticket',p_ticket_id,
  jsonb_build_object('message_id',v_message,'status',p_status));
 perform private.queue_maaref_notification(v_user,'courier_support_reply:'||p_ticket_id::text||':'||v_message::text,'courier_support',
  'رد جديد من دعم معارف','تم الرد على طلب الدعم: '||left(trim(p_body),180),'courier.html',jsonb_build_object('ticket_id',p_ticket_id));
 return v_message;
end;
$function$;

create or replace function public.admin_list_courier_sos_alerts(p_open_only boolean default true)
returns table(alert_id uuid,courier_user_id uuid,courier_email text,courier_name text,courier_source text,organization_name text,latitude double precision,longitude double precision,details text,status text,created_at timestamptz,resolution_note text)
language plpgsql stable security definer set search_path=''
as $function$
begin
 if auth.uid() is null or not public.admin_check_platform_permission('safety.read') then
  raise exception 'Safety read permission required' using errcode='42501';
 end if;
 return query
 select a.id,a.courier_user_id,u.email::text,
  coalesce(cp.display_name,split_part(u.email,'@',1)),a.courier_source,o.name,
  a.latitude,a.longitude,a.details,a.status,a.created_at,a.resolution_note
 from public.courier_sos_alerts a
 join auth.users u on u.id=a.courier_user_id
 left join public.platform_courier_profiles cp on cp.user_id=a.courier_user_id
 left join public.organizations o on o.id=a.organization_id
 where not p_open_only or a.status in ('open','acknowledged')
 order by a.created_at desc limit 100;
end;
$function$;

create or replace function public.admin_resolve_courier_sos_alert(p_alert_id uuid,p_status text,p_note text default '')
returns boolean
language plpgsql security definer set search_path=''
as $function$
declare v_courier uuid;v_old_status text;
begin
 if auth.uid() is null or not public.admin_check_platform_permission('safety.manage') then
  raise exception 'Safety manage permission required' using errcode='42501';
 end if;
 if p_status not in ('acknowledged','resolved','false_alarm') then raise exception 'Invalid alert status'; end if;
 select courier_user_id,status into v_courier,v_old_status
 from public.courier_sos_alerts where id=p_alert_id for update;
 if v_courier is null then raise exception 'SOS alert not found'; end if;
 update public.courier_sos_alerts set status=p_status,
  acknowledged_by=coalesce(acknowledged_by,auth.uid()),
  acknowledged_at=coalesce(acknowledged_at,now()),
  resolution_note=left(coalesce(p_note,''),1000),
  resolved_at=case when p_status in ('resolved','false_alarm') then now() else null end
 where id=p_alert_id;
 insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
 values(auth.uid(),'courier_sos.status_changed','courier_sos_alert',p_alert_id,
  jsonb_build_object('courier_user_id',v_courier,'before_status',v_old_status,'status',p_status,'note',left(coalesce(p_note,''),1000)));
 return true;
end;
$function$;

revoke all on function public.admin_list_courier_support_messages(uuid) from public,anon;
grant execute on function public.admin_list_courier_support_messages(uuid) to authenticated;
