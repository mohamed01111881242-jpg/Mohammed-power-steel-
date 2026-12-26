-- Recovered verbatim from hosted Supabase migration history.
-- Original hosted version: 20261213164259
-- Original hosted name: 20261213170000_unified_support_ticketing_and_assignment
-- Archived outside supabase/migrations to preserve history without replaying
-- this SQL under a different version number.

create table if not exists public.support_cases (
  id uuid primary key default gen_random_uuid(),
  requester_user_id uuid not null references auth.users(id) on delete cascade,
  sector text not null check (sector in ('customer','restaurant','courier','bus','professional','workshop','company','factory','supplier','contractor','delivery_company','platform')),
  category text not null default 'general',
  subject text not null check (char_length(trim(subject)) between 4 and 160),
  related_entity_type text,
  related_entity_id uuid,
  department text not null default 'general',
  status text not null default 'open' check (status in ('open','assigned','in_progress','waiting_requester','waiting_internal','resolved','closed')),
  priority text not null default 'normal' check (priority in ('low','normal','high','urgent')),
  assigned_to uuid references auth.users(id) on delete set null,
  assigned_at timestamptz,
  resolved_at timestamptz,
  closed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists support_cases_queue_idx
  on public.support_cases(status, priority, created_at)
  where status not in ('resolved','closed');
create index if not exists support_cases_assignee_idx
  on public.support_cases(assigned_to, status, updated_at);
create index if not exists support_cases_requester_idx
  on public.support_cases(requester_user_id, updated_at desc);

create table if not exists public.support_case_messages (
  id uuid primary key default gen_random_uuid(),
  case_id uuid not null references public.support_cases(id) on delete cascade,
  sender_user_id uuid not null references auth.users(id) on delete restrict,
  sender_role text not null check (sender_role in ('requester','agent','supervisor','system')),
  body text not null check (char_length(trim(body)) between 1 and 4000),
  is_internal boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists support_case_messages_case_idx
  on public.support_case_messages(case_id, created_at);

create table if not exists public.support_case_assignment_history (
  id uuid primary key default gen_random_uuid(),
  case_id uuid not null references public.support_cases(id) on delete cascade,
  from_user_id uuid references auth.users(id) on delete set null,
  to_user_id uuid references auth.users(id) on delete set null,
  actor_user_id uuid not null references auth.users(id) on delete restrict,
  action text not null check (action in ('claimed','transferred','released','reassigned')),
  reason text,
  created_at timestamptz not null default now()
);
create index if not exists support_case_assignment_history_case_idx
  on public.support_case_assignment_history(case_id, created_at desc);

alter table public.support_cases enable row level security;
alter table public.support_case_messages enable row level security;
alter table public.support_case_assignment_history enable row level security;

drop policy if exists support_cases_no_direct_access on public.support_cases;
create policy support_cases_no_direct_access on public.support_cases
  for all to authenticated using (false) with check (false);
drop policy if exists support_case_messages_no_direct_access on public.support_case_messages;
create policy support_case_messages_no_direct_access on public.support_case_messages
  for all to authenticated using (false) with check (false);
drop policy if exists support_case_assignment_history_no_direct_access on public.support_case_assignment_history;
create policy support_case_assignment_history_no_direct_access on public.support_case_assignment_history
  for all to authenticated using (false) with check (false);

create or replace function public.create_support_case(
  p_sector text, p_category text, p_subject text, p_message text,
  p_related_entity_type text default null, p_related_entity_id uuid default null,
  p_priority text default 'normal'
) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare v_case_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_sector not in ('customer','restaurant','courier','bus','professional','workshop','company','factory','supplier','contractor','delivery_company','platform') then
    raise exception 'Invalid support sector';
  end if;
  if char_length(trim(coalesce(p_subject,''))) not between 4 and 160 then raise exception 'Subject must be 4 to 160 characters'; end if;
  if char_length(trim(coalesce(p_message,''))) not between 1 and 4000 then raise exception 'Message must be 1 to 4000 characters'; end if;
  if coalesce(p_priority,'normal') not in ('low','normal','high','urgent') then raise exception 'Invalid priority'; end if;
  insert into public.support_cases(requester_user_id,sector,category,subject,related_entity_type,related_entity_id,priority)
  values(auth.uid(),p_sector,left(trim(coalesce(p_category,'general')),80),trim(p_subject),
         nullif(trim(coalesce(p_related_entity_type,'')),''),p_related_entity_id,coalesce(p_priority,'normal'))
  returning id into v_case_id;
  insert into public.support_case_messages(case_id,sender_user_id,sender_role,body)
  values(v_case_id,auth.uid(),'requester',trim(p_message));
  return v_case_id;
end;
$$;

create or replace function public.list_my_support_cases()
returns table(case_id uuid, sector text, category text, subject text, status text, priority text,
              assigned_to uuid, created_at timestamptz, updated_at timestamptz, last_message text)
language sql stable security definer set search_path = ''
as $$
  select c.id,c.sector,c.category,c.subject,c.status,c.priority,c.assigned_to,c.created_at,c.updated_at,
    (select m.body from public.support_case_messages m where m.case_id=c.id and not m.is_internal order by m.created_at desc limit 1)
  from public.support_cases c
  where c.requester_user_id=auth.uid()
  order by c.updated_at desc
  limit 100;
$$;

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
    and (v_manager or c.assigned_to=auth.uid() or c.assigned_to is null)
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
  if auth.uid() is null or not public.admin_check_platform_permission('support.read') then
    raise exception 'Support read permission required' using errcode='42501';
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

create or replace function public.support_transfer_case(p_case_id uuid,p_new_assignee uuid,p_reason text)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare v_current uuid; v_rows integer; v_target_ok boolean;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
  select assigned_to into v_current from public.support_cases where id=p_case_id for update;
  if not found then raise exception 'Support case not found'; end if;
  if not public.admin_check_platform_permission('support.manage') and v_current is distinct from auth.uid() then
    raise exception 'Only the assigned agent or support supervisor can transfer this case' using errcode='42501';
  end if;
  if p_new_assignee is not null then
    select exists(
      select 1 from public.platform_admin_staff s
      where s.user_id=p_new_assignee and s.is_active and 'support.read'=any(s.permissions)
      union all
      select 1 from public.platform_admins a where a.user_id=p_new_assignee
    ) into v_target_ok;
    if not coalesce(v_target_ok,false) then raise exception 'Target user is not an active support agent'; end if;
  end if;
  if char_length(trim(coalesce(p_reason,'')))<3 then raise exception 'Transfer reason is required'; end if;
  update public.support_cases
  set assigned_to=p_new_assignee, assigned_at=case when p_new_assignee is null then null else now() end,
      status=case when p_new_assignee is null then 'open' else 'assigned' end,
      updated_at=now()
  where id=p_case_id;
  insert into public.support_case_assignment_history(case_id,from_user_id,to_user_id,actor_user_id,action,reason)
  values(p_case_id,v_current,p_new_assignee,auth.uid(),case when p_new_assignee is null then 'released' else 'transferred' end,trim(p_reason));
  return true;
end;
$$;

create or replace function public.support_get_case_messages(p_case_id uuid)
returns table(message_id uuid,sender_user_id uuid,sender_role text,body text,is_internal boolean,created_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
declare v_case public.support_cases%rowtype; v_can_manage boolean;
begin
  select * into v_case from public.support_cases where id=p_case_id;
  if not found then raise exception 'Support case not found'; end if;
  v_can_manage := public.admin_check_platform_permission('support.manage');
  if auth.uid() is distinct from v_case.requester_user_id
     and auth.uid() is distinct from v_case.assigned_to
     and not v_can_manage then
    raise exception 'Not authorized to view this support case' using errcode='42501';
  end if;
  return query select m.id,m.sender_user_id,m.sender_role,m.body,m.is_internal,m.created_at
    from public.support_case_messages m where m.case_id=p_case_id
      and (not m.is_internal or v_can_manage or auth.uid()=v_case.assigned_to)
    order by m.created_at;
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
    if not public.admin_check_platform_permission('support.read') then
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

revoke all on public.support_cases,public.support_case_messages,public.support_case_assignment_history from anon,authenticated;
revoke all on function public.create_support_case(text,text,text,text,text,uuid,text) from public,anon;
revoke all on function public.list_my_support_cases() from public,anon;
revoke all on function public.support_list_queue(text,text) from public,anon;
revoke all on function public.support_claim_case(uuid) from public,anon;
revoke all on function public.support_transfer_case(uuid,uuid,text) from public,anon;
revoke all on function public.support_get_case_messages(uuid) from public,anon;
revoke all on function public.support_reply_case(uuid,text,text,boolean) from public,anon;
grant execute on function public.create_support_case(text,text,text,text,text,uuid,text) to authenticated;
grant execute on function public.list_my_support_cases() to authenticated;
grant execute on function public.support_list_queue(text,text) to authenticated;
grant execute on function public.support_claim_case(uuid) to authenticated;
grant execute on function public.support_transfer_case(uuid,uuid,text) to authenticated;
grant execute on function public.support_get_case_messages(uuid) to authenticated;
grant execute on function public.support_reply_case(uuid,text,text,boolean) to authenticated;

