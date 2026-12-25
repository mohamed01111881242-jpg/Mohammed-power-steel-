
alter table public.platform_admin_staff
  add column if not exists support_departments text[] not null default array['all']::text[];
alter table public.support_cases
  add column if not exists first_response_at timestamptz,
  add column if not exists last_agent_activity_at timestamptz,
  add column if not exists sla_due_at timestamptz,
  add column if not exists escalation_notified_at timestamptz;

drop function if exists public.support_list_agents();
create function public.support_list_agents()
returns table(user_id uuid, full_name text, email text, is_supervisor boolean, departments text[])
language plpgsql stable security definer set search_path = ''
as $$
begin
  if auth.uid() is null or not public.admin_check_platform_permission('support.read') then
    raise exception 'Support read permission required' using errcode='42501';
  end if;
  return query
  select s.user_id,coalesce(p.full_name,''),u.email::text,
         ('support.manage'=any(s.permissions) or exists(select 1 from public.platform_admins a where a.user_id=s.user_id)),
         s.support_departments
  from public.platform_admin_staff s
  join auth.users u on u.id=s.user_id
  left join public.profiles p on p.id=s.user_id
  where s.is_active and 'support.read'=any(s.permissions)
  union
  select a.user_id,coalesce(p.full_name,''),u.email::text,true,array['all']::text[]
  from public.platform_admins a
  join auth.users u on u.id=a.user_id
  left join public.profiles p on p.id=a.user_id
  order by 2,3;
end;
$$;
revoke all on function public.support_list_agents() from public,anon;
grant execute on function public.support_list_agents() to authenticated;

create or replace function public.support_set_agent_departments(p_user_id uuid,p_departments text[])
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare v_count integer;
begin
  if auth.uid() is null or not public.admin_check_platform_permission('support.manage') then
    raise exception 'Support manage permission required' using errcode='42501';
  end if;
  if p_departments is null or cardinality(p_departments)=0
     or exists(select 1 from unnest(p_departments) d where d not in ('all','restaurants','delivery','transport','marketplace','general')) then
    raise exception 'Invalid support department selection';
  end if;
  if 'all'=any(p_departments) and cardinality(p_departments)>1 then
    raise exception 'Select all departments alone or choose specific departments';
  end if;
  update public.platform_admin_staff
  set support_departments=p_departments,updated_at=now()
  where user_id=p_user_id and is_active and 'support.read'=any(permissions);
  get diagnostics v_count=row_count;
  if v_count=0 then raise exception 'Active support employee not found'; end if;
  insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'support.departments.update','platform_admin_staff',p_user_id,jsonb_build_object('departments',p_departments));
  return true;
end;
$$;
revoke all on function public.support_set_agent_departments(uuid,text[]) from public,anon;
grant execute on function public.support_set_agent_departments(uuid,text[]) to authenticated;

create or replace function public.support_transfer_case(p_case_id uuid,p_new_assignee uuid,p_reason text)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare v_current uuid; v_department text; v_rows integer; v_target_ok boolean;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
  select assigned_to,department into v_current,v_department from public.support_cases where id=p_case_id for update;
  if not found then raise exception 'Support case not found'; end if;
  if not public.admin_check_platform_permission('support.manage') and v_current is distinct from auth.uid() then
    raise exception 'Only the assigned agent or support supervisor can transfer this case' using errcode='42501';
  end if;
  if p_new_assignee is not null then
    select exists(
      select 1 from public.platform_admin_staff s
      where s.user_id=p_new_assignee and s.is_active and 'support.read'=any(s.permissions)
        and (s.support_departments @> array['all']::text[] or s.support_departments @> array[v_department]::text[] or s.support_departments @> array['general']::text[])
      union all
      select 1 from public.platform_admins a where a.user_id=p_new_assignee
    ) into v_target_ok;
    if not coalesce(v_target_ok,false) then raise exception 'Target user is not an active support agent for this department'; end if;
  end if;
  if char_length(trim(coalesce(p_reason,'')))<3 then raise exception 'Transfer reason is required'; end if;
  update public.support_cases
  set assigned_to=p_new_assignee, assigned_at=case when p_new_assignee is null then null else now() end,
      status=case when p_new_assignee is null then 'open' else 'assigned' end,
      escalation_notified_at=null,sla_due_at=case when p_new_assignee is null then null else now()+interval '10 minutes' end,
      updated_at=now()
  where id=p_case_id;
  insert into public.support_case_assignment_history(case_id,from_user_id,to_user_id,actor_user_id,action,reason)
  values(p_case_id,v_current,p_new_assignee,auth.uid(),case when p_new_assignee is null then 'released' else 'transferred' end,trim(p_reason));
  if p_new_assignee is not null then
    perform private.queue_maaref_notification(p_new_assignee,'support_case_transferred:'||p_case_id::text||':'||now()::text,
      'support_case','تم تحويل تذكرة دعم إليك','تم تحويل تذكرة دعم إليك: '||p_case_id::text,
      'support.html',jsonb_build_object('case_id',p_case_id,'department',v_department));
  end if;
  return true;
end;
$$;

create or replace function public.create_support_case(
  p_sector text, p_category text, p_subject text, p_message text,
  p_related_entity_type text default null, p_related_entity_id uuid default null,
  p_priority text default 'normal'
) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare v_case_id uuid; v_agent uuid; v_department text;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_sector not in ('customer','restaurant','courier','bus','professional','workshop','company','factory','supplier','contractor','delivery_company','platform') then raise exception 'Invalid support sector'; end if;
  if char_length(trim(coalesce(p_subject,''))) not between 4 and 160 then raise exception 'Subject must be 4 to 160 characters'; end if;
  if char_length(trim(coalesce(p_message,''))) not between 1 and 4000 then raise exception 'Message must be 1 to 4000 characters'; end if;
  if coalesce(p_priority,'normal') not in ('low','normal','high','urgent') then raise exception 'Invalid priority'; end if;
  v_department := case when p_sector='restaurant' then 'restaurants'
                       when p_sector in ('courier','delivery_company') then 'delivery'
                       when p_sector='bus' then 'transport'
                       else 'marketplace' end;
  insert into public.support_cases(requester_user_id,sector,category,subject,related_entity_type,related_entity_id,priority,department,sla_due_at)
  values(auth.uid(),p_sector,left(trim(coalesce(p_category,'general')),80),trim(p_subject),
         nullif(trim(coalesce(p_related_entity_type,'')),''),p_related_entity_id,coalesce(p_priority,'normal'),v_department,
         now()+case coalesce(p_priority,'normal') when 'urgent' then interval '5 minutes' when 'high' then interval '15 minutes' when 'low' then interval '60 minutes' else interval '30 minutes' end)
  returning id into v_case_id;

  select s.user_id into v_agent
  from public.platform_admin_staff s
  where s.is_active and 'support.read'=any(s.permissions)
    and (s.support_departments @> array['all']::text[] or s.support_departments @> array[v_department]::text[] or s.support_departments @> array['general']::text[])
  order by (select count(*) from public.support_cases c where c.assigned_to=s.user_id and c.status not in ('resolved','closed')) asc,
           s.updated_at asc,s.user_id
  for update of s skip locked limit 1;

  if v_agent is null then
    select a.user_id into v_agent
    from public.platform_admins a
    order by (select count(*) from public.support_cases c where c.assigned_to=a.user_id and c.status not in ('resolved','closed')) asc,
             a.granted_at asc,a.user_id
    for update of a skip locked limit 1;
  end if;

  if v_agent is not null then
    update public.support_cases set assigned_to=v_agent,assigned_at=now(),status='assigned' where id=v_case_id;
    insert into public.support_case_assignment_history(case_id,from_user_id,to_user_id,actor_user_id,action,reason)
    values(v_case_id,null,v_agent,auth.uid(),'reassigned','توزيع تلقائي حسب أقل عدد من التذاكر المفتوحة والقسم المختص');
  end if;
  insert into public.support_case_messages(case_id,sender_user_id,sender_role,body)
  values(v_case_id,auth.uid(),'requester',trim(p_message));
  if v_agent is not null then
    perform private.queue_maaref_notification(v_agent,'support_case_assigned:'||v_case_id::text,'support_case',
      'تذكرة دعم جديدة تم إسنادها إليك','تم إسناد تذكرة دعم جديدة: '||left(trim(p_subject),160),
      'support.html',jsonb_build_object('case_id',v_case_id,'sector',p_sector));
  end if;
  return v_case_id;
end;
$$;

create or replace function public.support_reply_case(p_case_id uuid,p_body text,p_status text default null,p_is_internal boolean default false)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare v_case public.support_cases%rowtype; v_message_id uuid; v_role text; v_manager boolean;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if char_length(trim(coalesce(p_body,''))) not between 1 and 4000 then raise exception 'Message must be 1 to 4000 characters'; end if;
  select * into v_case from public.support_cases where id=p_case_id for update;
  if not found then raise exception 'Support case not found'; end if;
  v_manager := public.admin_check_platform_permission('support.manage');
  if auth.uid()=v_case.requester_user_id then
    if v_case.status in ('resolved','closed') then raise exception 'This case is closed'; end if;
    if p_is_internal then raise exception 'Requesters cannot send internal notes'; end if;
    v_role := 'requester';
  elsif auth.uid()=v_case.assigned_to or v_manager then
    if not (public.admin_check_platform_permission('support.read') or v_manager) then raise exception 'Support read permission required' using errcode='42501'; end if;
    v_role := case when v_manager then 'supervisor' else 'agent' end;
  else
    raise exception 'Only the requester, assigned agent, or supervisor can reply' using errcode='42501';
  end if;
  if p_status is not null and p_status not in ('assigned','in_progress','waiting_requester','waiting_internal','resolved','closed','open') then raise exception 'Invalid support status'; end if;
  insert into public.support_case_messages(case_id,sender_user_id,sender_role,body,is_internal)
  values(p_case_id,auth.uid(),v_role,trim(p_body),coalesce(p_is_internal,false)) returning id into v_message_id;
  update public.support_cases set
    status=coalesce(p_status,case when v_role='requester' then 'open' else 'in_progress' end),
    updated_at=now(),
    first_response_at=case when v_role in ('agent','supervisor') then coalesce(first_response_at,now()) else first_response_at end,
    last_agent_activity_at=case when v_role in ('agent','supervisor') then now() else last_agent_activity_at end,
    sla_due_at=case when v_role in ('agent','supervisor') and coalesce(p_status,'') not in ('resolved','closed') then now()+interval '10 minutes'
                    when coalesce(p_status,'') in ('resolved','closed') then null
                    when v_role='requester' then now()+interval '10 minutes' else sla_due_at end,
    escalation_notified_at=case when v_role in ('agent','supervisor') then null else escalation_notified_at end,
    resolved_at=case when coalesce(p_status,'')='resolved' then now() when coalesce(p_status,'') in ('open','assigned','in_progress','waiting_requester','waiting_internal') then null else resolved_at end,
    closed_at=case when coalesce(p_status,'')='closed' then now() when coalesce(p_status,'')<>'closed' and p_status is not null then null else closed_at end
  where id=p_case_id;
  return v_message_id;
end;
$$;

create or replace function public.support_escalate_overdue_cases()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare r record; v_count integer:=0; a record;
begin
  if auth.uid() is null or not public.admin_check_platform_permission('support.manage') then
    raise exception 'Support manage permission required' using errcode='42501';
  end if;
  for r in
    update public.support_cases c
    set priority='urgent',escalation_notified_at=now(),updated_at=now()
    where c.sla_due_at is not null and c.sla_due_at<=now()
      and c.escalation_notified_at is null and c.status not in ('resolved','closed')
    returning c.id,c.subject,c.assigned_to,c.sector
  loop
    v_count:=v_count+1;
    for a in select user_id from public.platform_admins
    loop
      perform private.queue_maaref_notification(a.user_id,'support_case_escalated:'||r.id::text||':'||a.user_id::text,
        'support_case','تذكرة دعم تجاوزت وقت الاستجابة','التذكرة "'||left(r.subject,140)||'" تجاوزت زمن الاستجابة المحدد.',
        'support.html',jsonb_build_object('case_id',r.id,'assigned_to',r.assigned_to,'sector',r.sector));
    end loop;
  end loop;
  return v_count;
end;
$$;
revoke all on function public.support_escalate_overdue_cases() from public,anon;
grant execute on function public.support_escalate_overdue_cases() to authenticated;
