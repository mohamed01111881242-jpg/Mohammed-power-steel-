-- Commercial support hardening: capability checks, scoped staff directory, SLA-safe self-service.
-- Feature branch only. Review and test on an isolated database before any deployment.
begin;

create or replace function private.commercial_support_can_access_case(p_case_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select private.is_platform_admin() or exists(
  select 1 from commercial.support_cases c
  join commercial.support_staff s on s.user_id=auth.uid() and s.is_active and 'view'=any(s.capabilities)
  where c.id=p_case_id
   and (s.scope_type='all'
     or (s.scope_type='tenant' and c.target_type='tenant' and c.tenant_id=s.scope_id)
     or (s.scope_type='reseller' and c.target_type='reseller' and c.reseller_id=s.scope_id))
   and (s.support_level=3 or c.assigned_to=auth.uid()
     or (s.support_level>=2 and c.assigned_to is null))
 );
$$;
revoke all on function private.commercial_support_can_access_case(uuid) from public,anon,authenticated;

create or replace function public.commercial_support_create_case(
 p_target_type text,p_target_id uuid,p_subject text,p_category text,p_priority text,p_message text
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_case uuid;v_tenant uuid;v_reseller uuid;v_allowed boolean:=false;v_assignee uuid;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 if char_length(btrim(coalesce(p_subject,''))) not between 4 and 160 or char_length(btrim(coalesce(p_message,''))) not between 1 and 4000 then raise exception 'subject or message length is invalid' using errcode='22023'; end if;
 if p_priority not in ('low','normal','high','critical') then raise exception 'invalid priority' using errcode='22023'; end if;
 if p_target_type='tenant' then
  select t.id into v_tenant from commercial.business_tenants t
  join commercial.tenant_memberships m on m.tenant_id=t.id
  where t.id=p_target_id and t.status='active' and m.user_id=auth.uid() and m.membership_status='active' and m.member_role in ('owner','admin');
  v_allowed:=v_tenant is not null;
 elsif p_target_type='reseller' then
  select r.id into v_reseller from commercial.resellers r where r.id=p_target_id and r.owner_user_id=auth.uid() and r.status='active';
  v_allowed:=v_reseller is not null;
 else raise exception 'invalid support target' using errcode='22023';
 end if;
 if not v_allowed then raise exception 'active company owner/admin or active reseller owner access required' using errcode='42501'; end if;
 insert into commercial.support_cases(target_type,tenant_id,reseller_id,requester_user_id,subject,category,priority,department,sla_due_at)
 values(p_target_type,v_tenant,v_reseller,auth.uid(),btrim(p_subject),left(btrim(coalesce(p_category,'general')),80),p_priority,'support_l1',
  now()+case p_priority when 'critical' then interval '5 minutes' when 'high' then interval '15 minutes' when 'low' then interval '2 hours' else interval '30 minutes' end)
 returning id into v_case;
 select s.user_id into v_assignee from commercial.support_staff s
 where s.is_active and 'view'=any(s.capabilities)
  and (s.scope_type='all' or (s.scope_type='tenant' and p_target_type='tenant' and s.scope_id=p_target_id)
    or (s.scope_type='reseller' and p_target_type='reseller' and s.scope_id=p_target_id))
 order by (select count(*) from commercial.support_cases c where c.assigned_to=s.user_id and c.status not in ('resolved','closed')),s.support_level,s.created_at
 for update of s skip locked limit 1;
 if v_assignee is not null then update commercial.support_cases set assigned_to=v_assignee,status='assigned' where id=v_case; end if;
 insert into commercial.support_case_messages(case_id,sender_user_id,sender_kind,body)
 values(v_case,auth.uid(),case when p_target_type='tenant' then 'company' else 'reseller' end,btrim(p_message));
 insert into commercial.support_case_audit(case_id,actor_user_id,action,after_data,reason)
 values(v_case,auth.uid(),'case_created',jsonb_build_object('target_type',p_target_type,'target_id',p_target_id,'priority',p_priority,'assigned_to',v_assignee),'تم إنشاء تذكرة دعم');
 return v_case;
end $$;

create or replace function public.commercial_support_reply_case(p_case_id uuid,p_body text,p_is_internal boolean default false)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_case commercial.support_cases%rowtype;v_staff boolean;v_kind text;v_message uuid;v_can_reply boolean;
begin
 if auth.uid() is null or char_length(btrim(coalesce(p_body,''))) not between 1 and 4000 then raise exception 'authentication and valid message required' using errcode='22023'; end if;
 select * into v_case from commercial.support_cases where id=p_case_id for update;
 if not found then raise exception 'support case not found' using errcode='22023'; end if;
 v_staff:=private.commercial_support_can_access_case(p_case_id) or private.is_platform_admin();
 if v_staff then
  select private.is_platform_admin() or exists(select 1 from commercial.support_staff s where s.user_id=auth.uid() and s.is_active and 'reply'=any(s.capabilities)) into v_can_reply;
  if not v_can_reply then raise exception 'reply permission required' using errcode='42501'; end if;
  if p_is_internal and not (private.is_platform_admin() or exists(select 1 from commercial.support_staff s where s.user_id=auth.uid() and s.is_active and s.support_level>=2 and 'internal_note'=any(s.capabilities))) then raise exception 'internal notes require level 2/3 permission' using errcode='42501'; end if;
  v_kind:='staff';
 elsif p_is_internal then raise exception 'requesters cannot create internal notes' using errcode='42501';
 elsif not (v_case.requester_user_id=auth.uid()
   or exists(select 1 from commercial.tenant_memberships m where m.tenant_id=v_case.tenant_id and m.user_id=auth.uid() and m.membership_status='active' and m.member_role in ('owner','admin'))
   or exists(select 1 from commercial.resellers r where r.id=v_case.reseller_id and r.owner_user_id=auth.uid())) then raise exception 'support case access denied' using errcode='42501';
 else v_kind:=case when v_case.target_type='tenant' then 'company' else 'reseller' end;
 end if;
 insert into commercial.support_case_messages(case_id,sender_user_id,sender_kind,body,is_internal)
 values(p_case_id,auth.uid(),v_kind,btrim(p_body),coalesce(p_is_internal,false)) returning id into v_message;
 update commercial.support_cases set updated_at=now(),first_response_at=case when first_response_at is null and v_staff and not p_is_internal then now() else first_response_at end where id=p_case_id;
 insert into commercial.support_case_audit(case_id,actor_user_id,action,after_data)
 values(p_case_id,auth.uid(),case when p_is_internal then 'internal_note_added' else 'message_added' end,jsonb_build_object('message_id',v_message,'sender_kind',v_kind));
 return v_message;
end $$;

create or replace function public.commercial_support_set_case_status(p_case_id uuid,p_status text,p_reason text default null)
returns void language plpgsql security definer set search_path=''
as $$
declare v_case commercial.support_cases%rowtype;v_allowed boolean;
begin
 if auth.uid() is null or p_status not in ('in_progress','waiting_company','waiting_internal','resolved','closed') then raise exception 'authentication or valid status required' using errcode='22023'; end if;
 select * into v_case from commercial.support_cases where id=p_case_id for update;
 if not found or (not private.commercial_support_can_access_case(p_case_id) and not private.is_platform_admin()) then raise exception 'support case access denied' using errcode='42501'; end if;
 select private.is_platform_admin() or exists(select 1 from commercial.support_staff s where s.user_id=auth.uid() and s.is_active and 'change_status'=any(s.capabilities)) into v_allowed;
 if not v_allowed then raise exception 'change_status permission required' using errcode='42501'; end if;
 if p_status='waiting_internal' and not private.is_platform_admin() and not exists(select 1 from commercial.support_staff s where s.user_id=auth.uid() and s.is_active and s.support_level>=2) then raise exception 'internal escalation requires level 2/3' using errcode='42501'; end if;
 update commercial.support_cases set status=p_status,updated_at=now(),resolved_at=case when p_status in ('resolved','closed') then coalesce(resolved_at,now()) else null end,closed_at=case when p_status='closed' then now() else closed_at end where id=p_case_id;
 insert into commercial.support_case_audit(case_id,actor_user_id,action,before_data,after_data,reason)
 values(p_case_id,auth.uid(),'status_changed',jsonb_build_object('status',v_case.status),jsonb_build_object('status',p_status),nullif(btrim(coalesce(p_reason,'')),''));
end $$;

create or replace function public.commercial_support_decide_assist(p_session_id uuid,p_approve boolean)
returns void language plpgsql security definer set search_path=''
as $$
declare v_session commercial.support_assist_sessions%rowtype;v_case_id uuid;v_allowed boolean:=false;
begin
 select * into v_session from commercial.support_assist_sessions where id=p_session_id for update;
 if not found or v_session.status<>'pending' then raise exception 'pending assistance request not found' using errcode='22023'; end if;
 v_allowed:=exists(select 1 from commercial.tenant_memberships m where m.tenant_id=v_session.tenant_id and m.user_id=auth.uid() and m.membership_status='active' and m.member_role in ('owner','admin'));
 if not v_allowed then raise exception 'only the company owner/admin can approve or reject assisted access' using errcode='42501'; end if;
 v_case_id:=v_session.case_id;
 update commercial.support_assist_sessions set status=case when p_approve then 'approved' else 'rejected' end,approved_by=case when p_approve then auth.uid() else null end,starts_at=case when p_approve then now() else null end,expires_at=case when p_approve then now()+interval '30 minutes' else null end,decided_at=now() where id=p_session_id;
 insert into commercial.support_case_audit(case_id,actor_user_id,action,after_data)
 values(v_case_id,auth.uid(),case when p_approve then 'assist_consent_approved' else 'assist_consent_rejected' end,jsonb_build_object('session_id',p_session_id,'expires_at',case when p_approve then now()+interval '30 minutes' else null end));
end $$;

create or replace function public.commercial_support_list_staff(p_case_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_case commercial.support_cases%rowtype;v_level smallint;v_result jsonb;
begin
 if auth.uid() is null or not private.commercial_support_can_access_case(p_case_id) then raise exception 'support case access denied' using errcode='42501'; end if;
 select support_level into v_level from commercial.support_staff where user_id=auth.uid() and is_active and 'assign'=any(capabilities);
 if coalesce(v_level,0)<2 then raise exception 'assignment requires level 2/3 and assign permission' using errcode='42501'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('user_id',s.user_id,'support_level',s.support_level) order by s.support_level,s.created_at),'[]'::jsonb) into v_result
 from commercial.support_staff s where s.is_active and 'view'=any(s.capabilities)
 and (s.scope_type='all' or (s.scope_type='tenant' and v_case.target_type='tenant' and s.scope_id=v_case.tenant_id) or (s.scope_type='reseller' and v_case.target_type='reseller' and s.scope_id=v_case.reseller_id));
 return v_result;
end $$;

create or replace function public.commercial_support_my_notifications()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_result jsonb;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 select jsonb_build_object('unread_count',(select count(*) from commercial.support_notifications n where n.user_id=auth.uid() and not n.is_read),
 'items',coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'case_id',x.case_id,'event_type',x.event_type,'title',x.title,'body',x.body,'is_read',x.is_read,'created_at',x.created_at) order by x.created_at desc) from (select n.* from commercial.support_notifications n where n.user_id=auth.uid() order by n.created_at desc limit 30)x),'[]'::jsonb)) into v_result;
 return v_result;
end $$;

revoke all on function public.commercial_support_list_staff(uuid) from public,anon,authenticated;
grant execute on function public.commercial_support_list_staff(uuid) to authenticated;
revoke all on function public.commercial_support_my_notifications() from public,anon,authenticated;
grant execute on function public.commercial_support_my_notifications() to authenticated;
revoke all on function public.commercial_support_create_case(text,uuid,text,text,text,text) from public,anon,authenticated;
grant execute on function public.commercial_support_create_case(text,uuid,text,text,text,text) to authenticated;
revoke all on function public.commercial_support_reply_case(uuid,text,boolean) from public,anon,authenticated;
grant execute on function public.commercial_support_reply_case(uuid,text,boolean) to authenticated;
revoke all on function public.commercial_support_set_case_status(uuid,text,text) from public,anon,authenticated;
grant execute on function public.commercial_support_set_case_status(uuid,text,text) to authenticated;
revoke all on function public.commercial_support_decide_assist(uuid,boolean) from public,anon,authenticated;
grant execute on function public.commercial_support_decide_assist(uuid,boolean) to authenticated;
commit;
