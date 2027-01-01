-- Re-check delegated support permissions on every staff read/transfer path.
-- An old assignment must not preserve access after an agent is deactivated or loses support.read.

create or replace function public.support_get_case_messages(p_case_id uuid)
returns table(message_id uuid,sender_user_id uuid,sender_role text,body text,is_internal boolean,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
declare
  v_case public.support_cases%rowtype;
  v_manager boolean;
  v_is_assigned_agent boolean;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;

  select * into v_case from public.support_cases where id=p_case_id;
  if not found then
    raise exception 'Support case not found';
  end if;

  v_manager := public.admin_check_platform_permission('support.manage');
  v_is_assigned_agent := auth.uid() = v_case.assigned_to
    and public.admin_check_platform_permission('support.read');

  if auth.uid() is distinct from v_case.requester_user_id
     and not v_is_assigned_agent
     and not v_manager then
    raise exception 'Not authorized to view this support case' using errcode='42501';
  end if;

  return query
    select m.id,m.sender_user_id,m.sender_role,m.body,m.is_internal,m.created_at
    from public.support_case_messages m
    where m.case_id=p_case_id
      and (not m.is_internal or v_manager or v_is_assigned_agent)
    order by m.created_at;
end
$$;

create or replace function public.support_get_assignment_history(p_case_id uuid)
returns table(from_user_id uuid,from_name text,to_user_id uuid,to_name text,actor_user_id uuid,action text,reason text,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
declare
  v_assigned uuid;
  v_manager boolean;
  v_is_assigned_agent boolean;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;

  select assigned_to into v_assigned
  from public.support_cases where id=p_case_id;
  if not found then
    raise exception 'Support case not found';
  end if;

  v_manager := public.admin_check_platform_permission('support.manage');
  v_is_assigned_agent := auth.uid() = v_assigned
    and public.admin_check_platform_permission('support.read');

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
end
$$;

create or replace function public.support_transfer_case(p_case_id uuid,p_new_assignee uuid,p_reason text)
returns boolean
language plpgsql security definer set search_path=''
as $$
declare
  v_current uuid;
  v_department text;
  v_target_ok boolean;
  v_manager boolean;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;

  select assigned_to,department into v_current,v_department
  from public.support_cases where id=p_case_id for update;
  if not found then
    raise exception 'Support case not found';
  end if;

  v_manager := public.admin_check_platform_permission('support.manage');
  if not v_manager and (
    v_current is distinct from auth.uid()
    or not public.admin_check_platform_permission('support.read')
  ) then
    raise exception 'Only an active authorized support agent or supervisor can transfer this case'
      using errcode='42501';
  end if;

  if p_new_assignee is not null then
    select exists(
      select 1 from public.platform_admin_staff s
      where s.user_id=p_new_assignee and s.is_active
        and 'support.read'=any(s.permissions)
        and (s.support_departments @> array['all']::text[]
          or s.support_departments @> array[v_department]::text[]
          or s.support_departments @> array['general']::text[])
      union all
      -- Platform-owner membership is authoritative; do not bind authorization
      -- to a mutable email address.
      select 1 from public.platform_admins a
      where a.user_id=p_new_assignee
    ) into v_target_ok;
    if not coalesce(v_target_ok,false) then
      raise exception 'Target user is not an active support agent for this department';
    end if;
  end if;

  if char_length(trim(coalesce(p_reason,'')))<3 then
    raise exception 'Transfer reason is required';
  end if;

  update public.support_cases
  set assigned_to=p_new_assignee,
    assigned_at=case when p_new_assignee is null then null else now() end,
    status=case when p_new_assignee is null then 'open' else 'assigned' end,
    escalation_notified_at=null,
    sla_due_at=case when p_new_assignee is null then null else now()+interval '10 minutes' end,
    updated_at=now()
  where id=p_case_id;

  insert into public.support_case_assignment_history(
    case_id,from_user_id,to_user_id,actor_user_id,action,reason
  ) values(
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
end
$$;

revoke all on function public.support_get_case_messages(uuid) from public,anon;
revoke all on function public.support_get_assignment_history(uuid) from public,anon;
revoke all on function public.support_transfer_case(uuid,uuid,text) from public,anon;
grant execute on function public.support_get_case_messages(uuid) to authenticated;
grant execute on function public.support_get_assignment_history(uuid) to authenticated;
grant execute on function public.support_transfer_case(uuid,uuid,text) to authenticated;
