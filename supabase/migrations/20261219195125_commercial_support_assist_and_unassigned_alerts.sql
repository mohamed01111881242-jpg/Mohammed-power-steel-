-- Notify the platform owner about unassigned cases and the requester about assisted-access decisions.
begin;
create or replace function commercial.notify_support_case_event()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_requester uuid;v_assignee uuid;
begin
 if tg_table_name='support_cases' then
  if tg_op='INSERT' then
   if new.assigned_to is not null then
    insert into commercial.support_notifications(user_id,case_id,event_type,title,body)
    values(new.assigned_to,new.id,'case_created','تذكرة دعم جديدة','تم إسناد طلب جديد: '||new.subject);
   else
    insert into commercial.support_notifications(user_id,case_id,event_type,title,body)
    select a.user_id,new.id,'case_created','تذكرة تجارية غير مسندة','تحتاج التذكرة إلى تعيين موظف دعم: '||new.subject
    from public.platform_admins a;
   end if;
   if new.priority='critical' then
    insert into commercial.support_notifications(user_id,case_id,event_type,title,body)
    select a.user_id,new.id,'sla_warning','بلاغ تجاري حرج','بلاغ حرج من جهة تجارية: '||new.subject
    from public.platform_admins a;
   end if;
  elsif new.assigned_to is distinct from old.assigned_to and new.assigned_to is not null then
   insert into commercial.support_notifications(user_id,case_id,event_type,title,body)
   values(new.assigned_to,new.id,'case_assigned','تم إسناد تذكرة إليك',new.subject);
  end if;
  return new;
 elsif tg_table_name='support_case_messages' then
  select requester_user_id,assigned_to into v_requester,v_assignee from commercial.support_cases where id=new.case_id;
  if new.is_internal then return new; end if;
  if new.sender_user_id<>v_requester and v_requester is not null then
   insert into commercial.support_notifications(user_id,case_id,event_type,title,body)
   values(v_requester,new.case_id,'new_reply','رد جديد من فريق الدعم',left(new.body,180));
  end if;
  if new.sender_user_id<>v_assignee and v_assignee is not null then
   insert into commercial.support_notifications(user_id,case_id,event_type,title,body)
   values(v_assignee,new.case_id,'new_reply','رسالة جديدة في تذكرة',left(new.body,180));
  end if;
  return new;
 end if;
 return new;
end $$;

create or replace function commercial.notify_support_assist_decision()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 if old.status='pending' and new.status in ('approved','rejected') then
  insert into commercial.support_notifications(user_id,case_id,event_type,title,body)
  values(new.requested_by,new.case_id,'assist_decision',
   case when new.status='approved' then 'تمت الموافقة على طلب المساعدة' else 'تم رفض طلب المساعدة' end,
   case when new.status='approved' then 'وافق مسؤول الشركة على طلب المساعدة المحدد. لم يتم منح وصول فعلي تلقائيًا.' else 'رفض مسؤول الشركة طلب المساعدة.' end);
 end if;
 return new;
end $$;
revoke all on function commercial.notify_support_assist_decision() from public,anon,authenticated;
drop trigger if exists commercial_support_assist_notify on commercial.support_assist_sessions;
create trigger commercial_support_assist_notify after update of status on commercial.support_assist_sessions
for each row execute function commercial.notify_support_assist_decision();
commit;
