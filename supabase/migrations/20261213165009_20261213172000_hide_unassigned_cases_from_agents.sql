
create or replace function public.support_list_queue(p_status text default null, p_sector text default null)
returns table(case_id uuid, requester_user_id uuid, requester_name text, requester_email text,
              sector text, category text, subject text, department text, status text, priority text,
              assigned_to uuid, assigned_name text, created_at timestamptz, updated_at timestamptz,
              last_message text, last_sender_role text)
language plpgsql stable security definer set search_path = ''
as $$
declare v_manager boolean;
begin
  if auth.uid() is null or not public.admin_check_platform_permission('support.read') then
    raise exception 'Support read permission required' using errcode='42501';
  end if;
  v_manager := public.admin_check_platform_permission('support.manage');
  return query
  select c.id,c.requester_user_id,coalesce(pr.full_name,''),u.email::text,c.sector,c.category,c.subject,c.department,c.status,c.priority,
         c.assigned_to,coalesce(ap.full_name,''),c.created_at,c.updated_at,
         (select m.body from public.support_case_messages m where m.case_id=c.id and not m.is_internal order by m.created_at desc limit 1),
         (select m.sender_role from public.support_case_messages m where m.case_id=c.id and not m.is_internal order by m.created_at desc limit 1)
  from public.support_cases c
  join auth.users u on u.id=c.requester_user_id
  left join public.profiles pr on pr.id=c.requester_user_id
  left join public.profiles ap on ap.id=c.assigned_to
  where (p_status is null or c.status=p_status)
    and (p_sector is null or c.sector=p_sector)
    and (v_manager or c.assigned_to=auth.uid())
  order by case c.priority when 'urgent' then 0 when 'high' then 1 when 'normal' then 2 else 3 end,
           c.updated_at asc
  limit 300;
end;
$$;

create or replace function public.support_claim_case(p_case_id uuid)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare v_rows integer;
begin
  if auth.uid() is null or not public.admin_check_platform_permission('support.manage') then
    raise exception 'Only a support supervisor can claim an unassigned ticket' using errcode='42501';
  end if;
  update public.support_cases
  set assigned_to=auth.uid(), assigned_at=now(),
      status=case when status='open' then 'assigned' else status end,
      updated_at=now()
  where id=p_case_id and assigned_to is null and status not in ('resolved','closed');
  get diagnostics v_rows = row_count;
  if v_rows=1 then
    insert into public.support_case_assignment_history(case_id,from_user_id,to_user_id,actor_user_id,action)
    values(p_case_id,null,auth.uid(),auth.uid(),'claimed');
    return true;
  end if;
  return false;
end;
$$;
