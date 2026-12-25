-- Commercial support notifications and company self-service case list.
-- Feature branch only; do not apply to production before isolated DB tests.
begin;

create table if not exists commercial.support_notifications (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null references auth.users(id) on delete restrict,
 case_id uuid not null references commercial.support_cases(id) on delete restrict,
 event_type text not null check(event_type in ('case_created','case_assigned','new_reply','sla_warning','assist_decision')),
 title text not null,
 body text not null,
 is_read boolean not null default false,
 created_at timestamptz not null default now(),
 read_at timestamptz
);
create index if not exists commercial_support_notifications_user_idx
 on commercial.support_notifications(user_id,is_read,created_at desc);
alter table commercial.support_notifications enable row level security;
revoke all on commercial.support_notifications from public,anon,authenticated;

create or replace function commercial.notify_support_case_event()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_requester uuid;v_assignee uuid;v_case uuid;v_sender uuid;v_target uuid;v_title text;v_body text;v_event text;
begin
 if tg_table_name='support_cases' then
  v_case:=new.id;v_requester:=new.requester_user_id;v_assignee:=new.assigned_to;
  if tg_op='INSERT' then
   v_event:='case_created';v_title:='تذكرة دعم جديدة';v_body:='تم تسجيل طلب دعم جديد: '||new.subject;
   if v_assignee is not null then
    insert into commercial.support_notifications(user_id,case_id,event_type,title,body)
    values(v_assignee,v_case,v_event,v_title,v_body);
   end if;
  elsif new.assigned_to is distinct from old.assigned_to and new.assigned_to is not null then
   insert into commercial.support_notifications(user_id,case_id,event_type,title,body)
   values(new.assigned_to,v_case,'case_assigned','تم إسناد تذكرة إليك',new.subject);
  end if;
  return new;
 elsif tg_table_name='support_case_messages' then
  v_case:=new.case_id;v_sender:=new.sender_user_id;
  select requester_user_id,assigned_to into v_requester,v_assignee from commercial.support_cases where id=v_case;
  if new.is_internal then return new; end if;
  if v_sender<>v_requester and v_requester is not null then
   insert into commercial.support_notifications(user_id,case_id,event_type,title,body)
   values(v_requester,v_case,'new_reply','رد جديد من فريق الدعم',left(new.body,180));
  end if;
  if v_sender<>v_assignee and v_assignee is not null then
   insert into commercial.support_notifications(user_id,case_id,event_type,title,body)
   values(v_assignee,v_case,'new_reply','رسالة جديدة في تذكرة',left(new.body,180));
  end if;
  return new;
 end if;
 return new;
end;
$$;
revoke all on function commercial.notify_support_case_event() from public,anon,authenticated;
drop trigger if exists commercial_support_case_notify on commercial.support_cases;
create trigger commercial_support_case_notify after insert or update of assigned_to on commercial.support_cases
for each row execute function commercial.notify_support_case_event();
drop trigger if exists commercial_support_message_notify on commercial.support_case_messages;
create trigger commercial_support_message_notify after insert on commercial.support_case_messages
for each row execute function commercial.notify_support_case_event();

create or replace function public.commercial_support_my_cases()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_result jsonb;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 select coalesce(jsonb_agg(jsonb_build_object(
  'case_id',c.id,'target_type',c.target_type,'tenant_id',c.tenant_id,'reseller_id',c.reseller_id,
  'subject',c.subject,'category',c.category,'priority',c.priority,'status',c.status,
  'department',c.department,'assigned_to',c.assigned_to,'sla_due_at',c.sla_due_at,
  'created_at',c.created_at,'updated_at',c.updated_at,
  'last_message',(select m.body from commercial.support_case_messages m where m.case_id=c.id and not m.is_internal order by m.created_at desc limit 1)
 ) order by c.updated_at desc),'[]'::jsonb)
 into v_result
 from commercial.support_cases c
 where c.requester_user_id=auth.uid()
  or exists(select 1 from commercial.tenant_memberships m where m.tenant_id=c.tenant_id and m.user_id=auth.uid() and m.membership_status='active' and m.member_role in ('owner','admin'))
  or exists(select 1 from commercial.resellers r where r.id=c.reseller_id and r.owner_user_id=auth.uid());
 return v_result;
end;
$$;

create or replace function public.commercial_support_my_notifications()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_result jsonb;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 select jsonb_build_object(
  'unread_count',(select count(*) from commercial.support_notifications n where n.user_id=auth.uid() and not n.is_read),
  'items',coalesce((select jsonb_agg(jsonb_build_object('id',n.id,'case_id',n.case_id,'event_type',n.event_type,'title',n.title,'body',n.body,'is_read',n.is_read,'created_at',n.created_at) order by n.created_at desc)
   from commercial.support_notifications n where n.user_id=auth.uid() order by n.created_at desc limit 30),'[]'::jsonb)
 ) into v_result;
 return v_result;
end;
$$;

create or replace function public.commercial_support_mark_notification_read(p_notification_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 update commercial.support_notifications set is_read=true,read_at=now()
 where id=p_notification_id and user_id=auth.uid();
 if not found then raise exception 'notification not found' using errcode='42501'; end if;
end;
$$;

create or replace function public.commercial_support_dashboard()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_result jsonb;v_level smallint;
begin
 if auth.uid() is null or not private.commercial_support_is_staff() then raise exception 'commercial support staff access required' using errcode='42501'; end if;
 select support_level into v_level from commercial.support_staff where user_id=auth.uid() and is_active;
 select jsonb_build_object(
  'cases',coalesce((select jsonb_agg(jsonb_build_object(
   'case_id',c.id,'target_type',c.target_type,'tenant_id',c.tenant_id,'reseller_id',c.reseller_id,
   'company_name',coalesce(t.display_name,r.legal_name),'requester_user_id',c.requester_user_id,
   'subject',c.subject,'category',c.category,'priority',c.priority,'status',c.status,'department',c.department,
   'assigned_to',c.assigned_to,'sla_due_at',c.sla_due_at,'created_at',c.created_at,'updated_at',c.updated_at,
   'last_message',(select m.body from commercial.support_case_messages m where m.case_id=c.id and not m.is_internal order by m.created_at desc limit 1)
  ) order by case c.priority when 'critical' then 0 when 'high' then 1 when 'normal' then 2 else 3 end,c.created_at)
   from commercial.support_cases c left join commercial.business_tenants t on t.id=c.tenant_id left join commercial.resellers r on r.id=c.reseller_id
   where private.commercial_support_can_access_case(c.id)),'[]'::jsonb),
  'staff',case when v_level=3 or private.is_platform_admin() then coalesce((select jsonb_agg(jsonb_build_object('user_id',s.user_id,'support_level',s.support_level,'is_active',s.is_active,'scope_type',s.scope_type,'scope_id',s.scope_id,'capabilities',s.capabilities) order by s.support_level,s.created_at) from commercial.support_staff s),'[]'::jsonb) else '[]'::jsonb end,
  'metrics',jsonb_build_object('open_cases',(select count(*) from commercial.support_cases c where private.commercial_support_can_access_case(c.id) and c.status not in ('resolved','closed')),
   'critical_cases',(select count(*) from commercial.support_cases c where private.commercial_support_can_access_case(c.id) and c.priority='critical' and c.status not in ('resolved','closed')),
   'overdue_cases',(select count(*) from commercial.support_cases c where private.commercial_support_can_access_case(c.id) and c.sla_due_at<now() and c.status not in ('resolved','closed')))
 ) into v_result;
 return v_result;
end;
$$;

revoke all on function public.commercial_support_my_cases() from public,anon,authenticated;
revoke all on function public.commercial_support_my_notifications() from public,anon,authenticated;
revoke all on function public.commercial_support_mark_notification_read(uuid) from public,anon,authenticated;
grant execute on function public.commercial_support_my_cases() to authenticated;
grant execute on function public.commercial_support_my_notifications() to authenticated;
grant execute on function public.commercial_support_mark_notification_read(uuid) to authenticated;
grant execute on function public.commercial_support_dashboard() to authenticated;

commit;
