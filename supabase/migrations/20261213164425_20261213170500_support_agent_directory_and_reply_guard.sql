
create or replace function public.support_list_agents()
returns table(user_id uuid, full_name text, email text, is_supervisor boolean)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if auth.uid() is null or not public.admin_check_platform_permission('support.manage') then
    raise exception 'Support manage permission required' using errcode='42501';
  end if;
  return query
  select s.user_id,coalesce(p.full_name,''),u.email::text,
         ('support.manage'=any(s.permissions) or exists(select 1 from public.platform_admins a where a.user_id=s.user_id))
  from public.platform_admin_staff s
  join auth.users u on u.id=s.user_id
  left join public.profiles p on p.id=s.user_id
  where s.is_active and 'support.read'=any(s.permissions)
  union
  select a.user_id,coalesce(p.full_name,''),u.email::text,true
  from public.platform_admins a
  join auth.users u on u.id=a.user_id
  left join public.profiles p on p.id=a.user_id
  order by 2,3;
end;
$$;
revoke all on function public.support_list_agents() from public,anon;
grant execute on function public.support_list_agents() to authenticated;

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
    if not (public.admin_check_platform_permission('support.read') or v_manager) then
      raise exception 'Support read permission required' using errcode='42501';
    end if;
    v_role := case when v_manager then 'supervisor' else 'agent' end;
  else
    raise exception 'Only the requester, assigned agent, or supervisor can reply' using errcode='42501';
  end if;
  if p_status is not null and p_status not in ('assigned','in_progress','waiting_requester','waiting_internal','resolved','closed','open') then
    raise exception 'Invalid support status';
  end if;
  insert into public.support_case_messages(case_id,sender_user_id,sender_role,body,is_internal)
  values(p_case_id,auth.uid(),v_role,trim(p_body),coalesce(p_is_internal,false))
  returning id into v_message_id;
  update public.support_cases set
    status=coalesce(p_status,case when v_role='requester' then 'open' else 'in_progress' end),
    updated_at=now(),
    resolved_at=case when coalesce(p_status,'')='resolved' then now() when coalesce(p_status,'') in ('open','assigned','in_progress','waiting_requester','waiting_internal') then null else resolved_at end,
    closed_at=case when coalesce(p_status,'')='closed' then now() when coalesce(p_status,'')<>'closed' and p_status is not null then null else closed_at end
  where id=p_case_id;
  return v_message_id;
end;
$$;
