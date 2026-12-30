-- Enforce the current support department assignment on every agent read/write path.
-- Changing an agent's departments must immediately revoke access to cases outside the new scope.

create or replace function private.is_support_agent_for_department(
  p_user_id uuid,
  p_department text
) returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select p_user_id is not null
    and p_department is not null
    and exists (
      select 1
      from public.platform_admin_staff s
      where s.user_id = p_user_id
        and s.is_active
        and 'support.read' = any(s.permissions)
        and (
          s.support_departments @> array['all']::text[]
          or s.support_departments @> array[p_department]::text[]
          or s.support_departments @> array['general']::text[]
        )
    );
$function$;

-- Internal helper: only SECURITY DEFINER support RPCs may invoke it.
revoke all on function private.is_support_agent_for_department(uuid,text)
  from public, anon, authenticated;

create or replace function public.support_list_queue(
  p_status text default null,
  p_sector text default null
)
returns table(
  case_id uuid,requester_user_id uuid,requester_name text,requester_email text,
  sector text,category text,subject text,department text,status text,priority text,
  assigned_to uuid,assigned_name text,created_at timestamptz,updated_at timestamptz,
  last_message text,last_sender_role text
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_manager boolean;
begin
  v_manager := public.admin_check_platform_permission('support.manage');
  if auth.uid() is null
     or not (public.admin_check_platform_permission('support.read') or v_manager) then
    raise exception 'Support read permission required' using errcode='42501';
  end if;

  return query
    select c.id,c.requester_user_id,coalesce(pr.full_name,''),u.email::text,
      c.sector,c.category,c.subject,c.department,c.status,c.priority,c.assigned_to,
      coalesce(ap.full_name,''),c.created_at,c.updated_at,
      (select m.body from public.support_case_messages m
       where m.case_id=c.id and not m.is_internal
       order by m.created_at desc limit 1),
      (select m.sender_role from public.support_case_messages m
       where m.case_id=c.id and not m.is_internal
       order by m.created_at desc limit 1)
    from public.support_cases c
    join auth.users u on u.id=c.requester_user_id
    left join public.profiles pr on pr.id=c.requester_user_id
    left join public.profiles ap on ap.id=c.assigned_to
    where (p_status is null or c.status=p_status)
      and (p_sector is null or c.sector=p_sector)
      and (
        v_manager
        or (
          c.assigned_to=auth.uid()
          and private.is_support_agent_for_department(auth.uid(),c.department)
        )
      )
    order by case c.priority when 'urgent' then 0 when 'high' then 1
      when 'normal' then 2 else 3 end,c.updated_at asc
    limit 300;
end;
$function$;

create or replace function public.support_get_case_messages(p_case_id uuid)
returns table(
  message_id uuid,sender_user_id uuid,sender_role text,body text,
  is_internal boolean,created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_case public.support_cases%rowtype;
  v_manager boolean;
  v_is_assigned_agent boolean;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;

  select * into v_case from public.support_cases where id=p_case_id;
  if not found then raise exception 'Support case not found'; end if;

  v_manager := public.admin_check_platform_permission('support.manage');
  v_is_assigned_agent := auth.uid()=v_case.assigned_to
    and private.is_support_agent_for_department(auth.uid(),v_case.department);

  if auth.uid() is distinct from v_case.requester_user_id
     and not v_is_assigned_agent and not v_manager then
    raise exception 'Not authorized to view this support case' using errcode='42501';
  end if;

  return query
    select m.id,m.sender_user_id,m.sender_role,m.body,m.is_internal,m.created_at
    from public.support_case_messages m
    where m.case_id=p_case_id
      and (not m.is_internal or v_manager or v_is_assigned_agent)
    order by m.created_at;
end;
$function$;

create or replace function public.support_get_assignment_history(p_case_id uuid)
returns table(
  from_user_id uuid,from_name text,to_user_id uuid,to_name text,
  actor_user_id uuid,action text,reason text,created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_assigned uuid;
  v_department text;
  v_manager boolean;
  v_is_assigned_agent boolean;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;

  select assigned_to,department into v_assigned,v_department
  from public.support_cases where id=p_case_id;
  if not found then raise exception 'Support case not found'; end if;

  v_manager := public.admin_check_platform_permission('support.manage');
  v_is_assigned_agent := auth.uid()=v_assigned
    and private.is_support_agent_for_department(auth.uid(),v_department);

  if not v_is_assigned_agent and not v_manager then
    raise exception 'Not authorized to view assignment history' using errcode='42501';
  end if;

  return query
    select h.from_user_id,coalesce(fp.full_name,''),h.to_user_id,
      coalesce(tp.full_name,''),h.actor_user_id,h.action,h.reason,h.created_at
    from public.support_case_assignment_history h
    left join public.profiles fp on fp.id=h.from_user_id
    left join public.profiles tp on tp.id=h.to_user_id
    where h.case_id=p_case_id
    order by h.created_at;
end;
$function$;

create or replace function public.support_transfer_case(
  p_case_id uuid,p_new_assignee uuid,p_reason text
) returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_current uuid;
  v_department text;
  v_target_ok boolean;
  v_target_department text;
  v_manager boolean;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;

  select assigned_to,department into v_current,v_department
  from public.support_cases where id=p_case_id for update;
  if not found then raise exception 'Support case not found'; end if;

  v_manager := public.admin_check_platform_permission('support.manage');
  if not v_manager and (
    v_current is distinct from auth.uid()
    or not private.is_support_agent_for_department(auth.uid(),v_department)
  ) then
    raise exception 'Only an active authorized support agent or supervisor can transfer this case'
      using errcode='42501';
  end if;

  if p_new_assignee is not null then
    -- Same-department transfers keep the current department. A supervisor may
    -- hand a case to an agent in another single, explicit department; the case
    -- itself moves with the assignment so the recipient's scope remains valid.
    if private.is_support_agent_for_department(p_new_assignee,v_department) then
      v_target_department := v_department;
      v_target_ok := true;
    elsif v_manager then
      select s.support_departments[1]
        into v_target_department
      from public.platform_admin_staff s
      where s.user_id=p_new_assignee
        and s.is_active
        and 'support.read'=any(s.permissions)
        and cardinality(s.support_departments)=1
        and s.support_departments[1] not in ('all','general');
      v_target_ok := v_target_department is not null;
    else
      v_target_ok := false;
    end if;

    -- Platform-owner membership is authoritative; email can change.
    if not coalesce(v_target_ok,false) and exists (
      select 1 from public.platform_admins a where a.user_id=p_new_assignee
    ) then
      v_target_department := v_department;
      v_target_ok := true;
    end if;
    if not coalesce(v_target_ok,false) then
      raise exception 'Target user is not an active support agent in an eligible department';
    end if;
  end if;

  if char_length(trim(coalesce(p_reason,'')))<3 then
    raise exception 'Transfer reason is required';
  end if;

  update public.support_cases
  set assigned_to=p_new_assignee,
    department=coalesce(v_target_department,v_department),
    assigned_at=case when p_new_assignee is null then null else now() end,
    status=case when p_new_assignee is null then 'open' else 'assigned' end,
    escalation_notified_at=null,
    sla_due_at=case when p_new_assignee is null then null else now()+interval '10 minutes' end,
    updated_at=now()
  where id=p_case_id;

  insert into public.support_case_assignment_history(
    case_id,from_user_id,to_user_id,actor_user_id,action,reason
  ) values (
    p_case_id,v_current,p_new_assignee,auth.uid(),
    case when p_new_assignee is null then 'released' else 'transferred' end,
    trim(p_reason)
  );

  if p_new_assignee is not null then
    perform private.queue_maaref_notification(
      p_new_assignee,
      'support_case_transferred:'||p_case_id::text||':'||now()::text,
      'system','تم تحويل تذكرة دعم إليك',
      'تم تحويل تذكرة دعم إليك: '||p_case_id::text,
      'support.html',
      jsonb_build_object('case_id',p_case_id,'department',v_department)
    );
  end if;
  return true;
end;
$function$;

create or replace function public.support_reply_case(
  p_case_id uuid,p_body text,p_status text default null,p_is_internal boolean default false
) returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_case public.support_cases%rowtype;
  v_message_id uuid;
  v_role text;
  v_manager boolean;
  v_is_assigned_agent boolean;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  if char_length(trim(coalesce(p_body,''))) not between 1 and 4000 then
    raise exception 'Message must be 1 to 4000 characters';
  end if;

  select * into v_case from public.support_cases where id=p_case_id for update;
  if not found then raise exception 'Support case not found'; end if;

  v_manager := public.admin_check_platform_permission('support.manage');
  v_is_assigned_agent := auth.uid()=v_case.assigned_to
    and private.is_support_agent_for_department(auth.uid(),v_case.department);

  if auth.uid()=v_case.requester_user_id then
    if v_case.status in ('resolved','closed') then raise exception 'This case is closed'; end if;
    if p_is_internal then raise exception 'Requesters cannot send internal notes'; end if;
    v_role := 'requester';
  elsif v_is_assigned_agent or v_manager then
    if not (private.is_support_agent_for_department(auth.uid(),v_case.department) or v_manager) then
      raise exception 'Support read permission required' using errcode='42501';
    end if;
    v_role := case when v_manager then 'supervisor' else 'agent' end;
  else
    raise exception 'Only the requester, assigned active support agent, or supervisor can reply'
      using errcode='42501';
  end if;

  if p_status is not null and p_status not in (
    'assigned','in_progress','waiting_requester','waiting_internal','resolved','closed','open'
  ) then raise exception 'Invalid support status'; end if;

  insert into public.support_case_messages(
    case_id,sender_user_id,sender_role,body,is_internal
  ) values (
    p_case_id,auth.uid(),v_role,trim(p_body),coalesce(p_is_internal,false)
  ) returning id into v_message_id;

  update public.support_cases
  set status=coalesce(p_status,case when v_role='requester' then 'open' else 'in_progress' end),
    updated_at=now(),
    first_response_at=case when v_role in ('agent','supervisor')
      then coalesce(first_response_at,now()) else first_response_at end,
    last_agent_activity_at=case when v_role in ('agent','supervisor')
      then now() else last_agent_activity_at end,
    sla_due_at=case
      when v_role in ('agent','supervisor') and coalesce(p_status,'') not in ('resolved','closed')
        then now()+interval '10 minutes'
      when coalesce(p_status,'') in ('resolved','closed') then null
      when v_role='requester' then now()+interval '10 minutes'
      else sla_due_at end,
    escalation_notified_at=case when v_role in ('agent','supervisor')
      then null else escalation_notified_at end,
    resolved_at=case when coalesce(p_status,'')='resolved' then now()
      when coalesce(p_status,'') in ('open','assigned','in_progress','waiting_requester','waiting_internal')
        then null else resolved_at end,
    closed_at=case when coalesce(p_status,'')='closed' then now()
      when coalesce(p_status,'')<>'closed' and p_status is not null then null else closed_at end
  where id=p_case_id;

  return v_message_id;
end;
$function$;

-- Keep the SLA response limited to cases the agent is still authorized to handle.
drop function if exists public.support_get_queue_sla_status();
create function public.support_get_queue_sla_status()
returns table(
  case_id uuid,sla_due_at timestamptz,escalation_notified_at timestamptz,
  sla_remaining_seconds integer,sla_paused_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_manager boolean;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;

  v_manager := public.admin_check_platform_permission('support.manage');
  if not v_manager and not public.admin_check_platform_permission('support.read') then
    raise exception 'Support read permission required' using errcode='42501';
  end if;

  return query
    select c.id,c.sla_due_at,c.escalation_notified_at,
      c.sla_remaining_seconds,c.sla_paused_at
    from public.support_cases c
    where c.status not in ('resolved','closed')
      and (
        v_manager
        or (
          c.assigned_to=auth.uid()
          and private.is_support_agent_for_department(auth.uid(),c.department)
        )
      )
    order by c.sla_due_at asc nulls last;
end;
$function$;

revoke all on function public.support_list_queue(text,text) from public,anon;
revoke all on function public.support_get_case_messages(uuid) from public,anon;
revoke all on function public.support_get_assignment_history(uuid) from public,anon;
revoke all on function public.support_transfer_case(uuid,uuid,text) from public,anon;
revoke all on function public.support_reply_case(uuid,text,text,boolean) from public,anon;
revoke all on function public.support_get_queue_sla_status() from public,anon;

grant execute on function public.support_list_queue(text,text) to authenticated;
grant execute on function public.support_get_case_messages(uuid) to authenticated;
grant execute on function public.support_get_assignment_history(uuid) to authenticated;
grant execute on function public.support_transfer_case(uuid,uuid,text) to authenticated;
grant execute on function public.support_reply_case(uuid,text,text,boolean) to authenticated;
grant execute on function public.support_get_queue_sla_status() to authenticated;
