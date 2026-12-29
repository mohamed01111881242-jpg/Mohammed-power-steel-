-- Re-check current department membership on every support-agent read/write path.
-- A stale assignment must not preserve access after an agent loses the ticket department.
-- Support managers retain their existing oversight path; requesters retain access to their own cases.

create or replace function private.support_agent_has_department(
  p_user_id uuid,
  p_department text
) returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.platform_admin_staff s
    where s.user_id = p_user_id
      and s.is_active
      and 'support.read' = any(s.permissions)
      and (
        s.support_departments @> array['all']::text[]
        or s.support_departments @> array[coalesce(p_department, 'general')]::text[]
        or s.support_departments @> array['general']::text[]
      )
  );
$$;

revoke all on function private.support_agent_has_department(uuid, text) from public, anon, authenticated;

create or replace function public.support_list_queue(
  p_status text default null,
  p_sector text default null
)
returns table(
  case_id uuid, requester_user_id uuid, requester_name text, requester_email text,
  sector text, category text, subject text, department text, status text, priority text,
  assigned_to uuid, assigned_name text, created_at timestamptz, updated_at timestamptz,
  last_message text, last_sender_role text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_manager boolean;
begin
  v_manager := public.admin_check_platform_permission('support.manage');
  if auth.uid() is null
     or not (public.admin_check_platform_permission('support.read') or v_manager) then
    raise exception 'Support read permission required' using errcode = '42501';
  end if;

  return query
  select
    c.id, c.requester_user_id, coalesce(pr.full_name, ''), u.email::text,
    c.sector, c.category, c.subject, c.department, c.status, c.priority,
    c.assigned_to, coalesce(ap.full_name, ''), c.created_at, c.updated_at,
    (select m.body from public.support_case_messages m
      where m.case_id = c.id and not m.is_internal
      order by m.created_at desc limit 1),
    (select m.sender_role from public.support_case_messages m
      where m.case_id = c.id and not m.is_internal
      order by m.created_at desc limit 1)
  from public.support_cases c
  join auth.users u on u.id = c.requester_user_id
  left join public.profiles pr on pr.id = c.requester_user_id
  left join public.profiles ap on ap.id = c.assigned_to
  where (p_status is null or c.status = p_status)
    and (p_sector is null or c.sector = p_sector)
    and (
      v_manager
      or (
        c.assigned_to = auth.uid()
        and private.support_agent_has_department(auth.uid(), c.department)
      )
    )
  order by
    case c.priority when 'urgent' then 0 when 'high' then 1 when 'normal' then 2 else 3 end,
    c.updated_at asc
  limit 300;
end;
$$;

create or replace function public.support_get_case_messages(p_case_id uuid)
returns table(
  message_id uuid, sender_user_id uuid, sender_role text, body text,
  is_internal boolean, created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_case public.support_cases%rowtype;
  v_manager boolean;
begin
  select * into v_case from public.support_cases where id = p_case_id;
  if not found then raise exception 'Support case not found'; end if;

  v_manager := public.admin_check_platform_permission('support.manage');
  if auth.uid() is null
     or (
       auth.uid() is distinct from v_case.requester_user_id
       and not v_manager
       and (
         auth.uid() is distinct from v_case.assigned_to
         or not private.support_agent_has_department(auth.uid(), v_case.department)
       )
     ) then
    raise exception 'Not authorized to view this support case' using errcode = '42501';
  end if;

  return query
  select m.id, m.sender_user_id, m.sender_role, m.body, m.is_internal, m.created_at
  from public.support_case_messages m
  where m.case_id = p_case_id
    and (not m.is_internal or v_manager or auth.uid() = v_case.assigned_to)
  order by m.created_at;
end;
$$;

create or replace function public.support_get_case_context(p_case_id uuid)
returns table(
  related_entity_type text, related_entity_id uuid, related_label text, related_status text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_case public.support_cases%rowtype;
  v_manager boolean;
begin
  select * into v_case from public.support_cases where id = p_case_id;
  if not found then raise exception 'Support case not found'; end if;

  v_manager := public.admin_check_platform_permission('support.manage');
  if auth.uid() is null
     or (
       auth.uid() is distinct from v_case.requester_user_id
       and not v_manager
       and (
         auth.uid() is distinct from v_case.assigned_to
         or not private.support_agent_has_department(auth.uid(), v_case.department)
       )
     ) then
    raise exception 'Not authorized to view this support case' using errcode = '42501';
  end if;

  if v_case.related_entity_type = 'service_request' then
    return query
      select 'service_request'::text, sr.id, coalesce(sr.title, 'طلب خدمة'), sr.status::text
      from public.service_requests sr where sr.id = v_case.related_entity_id;
  elsif v_case.related_entity_type = 'bus_booking' then
    return query
      select 'bus_booking'::text, b.id,
        concat('حجز باص: ', coalesce(b.pickup_label, 'ركوب'), ' ← ', coalesce(b.dropoff_label, 'الوجهة')),
        b.status::text
      from public.bus_bookings b where b.id = v_case.related_entity_id;
  else
    return query select null::text, null::uuid, null::text, null::text;
  end if;
end;
$$;

create or replace function public.support_get_assignment_history(p_case_id uuid)
returns table(
  from_user_id uuid, from_name text, to_user_id uuid, to_name text,
  actor_user_id uuid, action text, reason text, created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_case public.support_cases%rowtype;
  v_manager boolean;
begin
  select * into v_case from public.support_cases where id = p_case_id;
  if not found then raise exception 'Support case not found'; end if;

  v_manager := public.admin_check_platform_permission('support.manage');
  if auth.uid() is null
     or (
       not v_manager
       and (
         auth.uid() is distinct from v_case.assigned_to
         or not private.support_agent_has_department(auth.uid(), v_case.department)
       )
     ) then
    raise exception 'Not authorized to view assignment history' using errcode = '42501';
  end if;

  return query
  select
    h.from_user_id, coalesce(fp.full_name, ''), h.to_user_id, coalesce(tp.full_name, ''),
    h.actor_user_id, h.action, h.reason, h.created_at
  from public.support_case_assignment_history h
  left join public.profiles fp on fp.id = h.from_user_id
  left join public.profiles tp on tp.id = h.to_user_id
  where h.case_id = p_case_id
  order by h.created_at;
end;
$$;

create or replace function public.support_reply_case(
  p_case_id uuid, p_body text, p_status text default null, p_is_internal boolean default false
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_case public.support_cases%rowtype;
  v_message_id uuid;
  v_role text;
  v_manager boolean;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode = '42501'; end if;
  if char_length(trim(coalesce(p_body, ''))) not between 1 and 4000 then
    raise exception 'Message must be 1 to 4000 characters';
  end if;

  select * into v_case from public.support_cases where id = p_case_id for update;
  if not found then raise exception 'Support case not found'; end if;

  v_manager := public.admin_check_platform_permission('support.manage');
  if auth.uid() = v_case.requester_user_id then
    if v_case.status in ('resolved', 'closed') then raise exception 'This case is closed'; end if;
    if p_is_internal then raise exception 'Requesters cannot send internal notes'; end if;
    v_role := 'requester';
  elsif auth.uid() = v_case.assigned_to or v_manager then
    if not (public.admin_check_platform_permission('support.read') or v_manager) then
      raise exception 'Support read permission required' using errcode = '42501';
    end if;
    if not v_manager
       and not private.support_agent_has_department(auth.uid(), v_case.department) then
      raise exception 'Support department access required' using errcode = '42501';
    end if;
    v_role := case when v_manager then 'supervisor' else 'agent' end;
  else
    raise exception 'Only the requester, assigned agent, or supervisor can reply' using errcode = '42501';
  end if;

  if v_role = 'requester' and p_status is not null and p_status <> 'open' then
    raise exception 'Requesters cannot change support status' using errcode = '42501';
  end if;

  if p_status is not null
     and p_status not in ('assigned', 'in_progress', 'waiting_requester', 'waiting_internal', 'resolved', 'closed', 'open') then
    raise exception 'Invalid support status';
  end if;

  insert into public.support_case_messages(case_id, sender_user_id, sender_role, body, is_internal)
  values (p_case_id, auth.uid(), v_role, trim(p_body), coalesce(p_is_internal, false))
  returning id into v_message_id;

  update public.support_cases set
    status = coalesce(p_status, case when v_role = 'requester' then 'open' else 'in_progress' end),
    updated_at = now(),
    first_response_at = case when v_role in ('agent', 'supervisor') then coalesce(first_response_at, now()) else first_response_at end,
    last_agent_activity_at = case when v_role in ('agent', 'supervisor') then now() else last_agent_activity_at end,
    sla_due_at = case
      when v_role in ('agent', 'supervisor') and coalesce(p_status, '') not in ('resolved', 'closed') then now() + interval '10 minutes'
      when coalesce(p_status, '') in ('resolved', 'closed') then null
      when v_role = 'requester' then now() + interval '10 minutes'
      else sla_due_at
    end,
    escalation_notified_at = case when v_role in ('agent', 'supervisor') then null else escalation_notified_at end,
    resolved_at = case
      when coalesce(p_status, '') = 'resolved' then now()
      when coalesce(p_status, '') in ('open', 'assigned', 'in_progress', 'waiting_requester', 'waiting_internal') then null
      else resolved_at
    end,
    closed_at = case
      when coalesce(p_status, '') = 'closed' then now()
      when coalesce(p_status, '') <> 'closed' and p_status is not null then null
      else closed_at
    end
  where id = p_case_id;

  if v_role in ('agent', 'supervisor') and not coalesce(p_is_internal, false) then
    perform private.queue_maaref_notification(
      v_case.requester_user_id, 'support_case_reply:' || v_message_id::text, 'system',
      'رد جديد من دعم معارف', 'تم الرد على تذكرتك: ' || left(trim(p_body), 180),
      'app.html', jsonb_build_object('case_id', p_case_id)
    );
  elsif v_role = 'requester' and v_case.assigned_to is not null then
    perform private.queue_maaref_notification(
      v_case.assigned_to, 'support_case_customer_reply:' || v_message_id::text, 'system',
      'رد جديد من صاحب التذكرة', 'تمت إضافة رد جديد إلى التذكرة: ' || left(trim(p_body), 180),
      'support.html', jsonb_build_object('case_id', p_case_id)
    );
  end if;

  return v_message_id;
end;
$$;

create or replace function public.support_transfer_case(
  p_case_id uuid, p_new_assignee uuid, p_reason text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_current uuid;
  v_department text;
  v_rows integer;
  v_target_ok boolean;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode = '42501'; end if;

  select assigned_to, department into v_current, v_department
  from public.support_cases where id = p_case_id for update;
  if not found then raise exception 'Support case not found'; end if;

  if not public.admin_check_platform_permission('support.manage') then
    if v_current is distinct from auth.uid() then
      raise exception 'Only the assigned agent or support supervisor can transfer this case' using errcode = '42501';
    end if;
    if not private.support_agent_has_department(auth.uid(), v_department) then
      raise exception 'Support department access required' using errcode = '42501';
    end if;
  end if;

  if p_new_assignee is not null then
    select exists (
      select 1
      from public.platform_admin_staff s
      where s.user_id = p_new_assignee
        and s.is_active
        and 'support.read' = any(s.permissions)
        and (
          s.support_departments @> array['all']::text[]
          or s.support_departments @> array[v_department]::text[]
          or s.support_departments @> array['general']::text[]
        )
      union all
      select 1
      from public.platform_admins a
      join auth.users u on u.id = a.user_id
      where a.user_id = p_new_assignee
        and lower(u.email) = 'mohamed01111881242@gmail.com'
    ) into v_target_ok;

    if not coalesce(v_target_ok, false) then
      raise exception 'Target user is not an active support agent for this department';
    end if;
  end if;

  if char_length(trim(coalesce(p_reason, ''))) < 3 then
    raise exception 'Transfer reason is required';
  end if;

  update public.support_cases
  set assigned_to = p_new_assignee,
      assigned_at = case when p_new_assignee is null then null else now() end,
      status = case when p_new_assignee is null then 'open' else 'assigned' end,
      escalation_notified_at = null,
      sla_due_at = case when p_new_assignee is null then null else now() + interval '10 minutes' end,
      updated_at = now()
  where id = p_case_id;

  insert into public.support_case_assignment_history(
    case_id, from_user_id, to_user_id, actor_user_id, action, reason
  )
  values (
    p_case_id, v_current, p_new_assignee, auth.uid(),
    case when p_new_assignee is null then 'released' else 'transferred' end,
    trim(p_reason)
  );

  if p_new_assignee is not null then
    perform private.queue_maaref_notification(
      p_new_assignee,
      'support_case_transferred:' || p_case_id::text || ':' || now()::text,
      'system', 'تم تحويل تذكرة دعم إليك',
      'تم تحويل تذكرة دعم إليك: ' || p_case_id::text,
      'support.html', jsonb_build_object('case_id', p_case_id, 'department', v_department)
    );
  end if;

  return true;
end;
$$;

revoke all on function public.support_list_queue(text, text) from public, anon;
revoke all on function public.support_get_case_messages(uuid) from public, anon;
revoke all on function public.support_get_case_context(uuid) from public, anon;
revoke all on function public.support_get_assignment_history(uuid) from public, anon;
revoke all on function public.support_reply_case(uuid, text, text, boolean) from public, anon;
revoke all on function public.support_transfer_case(uuid, uuid, text) from public, anon;

grant execute on function public.support_list_queue(text, text) to authenticated;
grant execute on function public.support_get_case_messages(uuid) to authenticated;
grant execute on function public.support_get_case_context(uuid) to authenticated;
grant execute on function public.support_get_assignment_history(uuid) to authenticated;
grant execute on function public.support_reply_case(uuid, text, text, boolean) to authenticated;
grant execute on function public.support_transfer_case(uuid, uuid, text) to authenticated;


-- Preserve the existing RPC contract while minimizing staff directory data.
-- The email column remains for compatibility but is always NULL; support clients
-- only need the staff UUID, display name, supervisor flag, and departments.
create or replace function public.support_list_agents()
returns table(
  user_id uuid,
  full_name text,
  email text,
  is_supervisor boolean,
  departments text[]
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or not (
    public.admin_check_platform_permission('support.read')
    or public.admin_check_platform_permission('support.manage')
  ) then
    raise exception 'Support read permission required' using errcode = '42501';
  end if;

  return query
  select
    s.user_id,
    coalesce(p.full_name, ''),
    null::text,
    exists(select 1 from public.platform_admins a where a.user_id = s.user_id),
    s.support_departments
  from public.platform_admin_staff s
  left join public.profiles p on p.id = s.user_id
  where s.is_active and 'support.read' = any(s.permissions)

  union

  select
    a.user_id,
    coalesce(p.full_name, ''),
    null::text,
    true,
    array['all']::text[]
  from public.platform_admins a
  left join public.profiles p on p.id = a.user_id
  join auth.users u on u.id = a.user_id
  where lower(u.email) = 'mohamed01111881242@gmail.com'
  order by 2;
end;
$$;

revoke all on function public.support_list_agents() from public, anon;
grant execute on function public.support_list_agents() to authenticated;
