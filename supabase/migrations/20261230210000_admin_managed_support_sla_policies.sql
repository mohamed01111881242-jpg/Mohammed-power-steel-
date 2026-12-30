-- Admin-managed response SLA policies, audited on every change.
create table if not exists public.support_sla_policies (
  priority text primary key check (priority in ('low','normal','high','urgent')),
  response_minutes integer not null check (response_minutes between 1 and 10080),
  updated_by uuid references auth.users(id),
  updated_at timestamptz not null default now()
);

alter table public.support_sla_policies enable row level security;
revoke all on table public.support_sla_policies from public, anon, authenticated;

insert into public.support_sla_policies(priority,response_minutes)
values ('urgent',5),('high',15),('normal',30),('low',60)
on conflict (priority) do nothing;

create or replace function public.support_get_sla_policies()
returns table(priority text,response_minutes integer,updated_at timestamptz,updated_by uuid)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
     or not public.admin_check_platform_permission('support.manage') then
    raise exception 'Support manage permission required' using errcode='42501';
  end if;

  return query
    select p.priority,p.response_minutes,p.updated_at,p.updated_by
    from public.support_sla_policies p
    order by case p.priority when 'urgent' then 0 when 'high' then 1 when 'normal' then 2 else 3 end;
end;
$function$;

create or replace function public.support_update_sla_policy(
  p_priority text,
  p_response_minutes integer
) returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_old public.support_sla_policies%rowtype;
begin
  if auth.uid() is null
     or not public.admin_check_platform_permission('support.manage') then
    raise exception 'Support manage permission required' using errcode='42501';
  end if;

  if p_priority not in ('low','normal','high','urgent')
     or p_response_minutes is null
     or p_response_minutes not between 1 and 10080 then
    raise exception 'Invalid SLA policy values';
  end if;

  select * into v_old
  from public.support_sla_policies
  where priority=p_priority
  for update;

  if not found then
    raise exception 'SLA policy not found';
  end if;

  if v_old.response_minutes = p_response_minutes then
    return true;
  end if;

  update public.support_sla_policies
  set response_minutes=p_response_minutes,
      updated_by=auth.uid(),
      updated_at=now()
  where priority=p_priority;

  insert into public.platform_admin_audit_log(
    actor_user_id,action,entity_type,entity_id,details
  ) values (
    auth.uid(),
    'support.sla_policy.update',
    'support_sla_policy',
    null,
    jsonb_build_object(
      'priority',p_priority,
      'previous_response_minutes',v_old.response_minutes,
      'response_minutes',p_response_minutes,
      'updated_at',now()
    )
  );

  return true;
end;
$function$;

create or replace function private.normalize_support_case_sla_deadline()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_minutes integer;
begin
  if new.sla_due_at is null then
    return new;
  end if;

  if tg_op = 'UPDATE'
     and new.sla_due_at is not distinct from old.sla_due_at then
    return new;
  end if;

  select p.response_minutes into v_minutes
  from public.support_sla_policies p
  where p.priority=coalesce(new.priority,'normal');

  if v_minutes is null then
    v_minutes := case coalesce(new.priority,'normal')
      when 'urgent' then 5
      when 'high' then 15
      when 'low' then 60
      else 30
    end;
  end if;

  new.sla_due_at := now() + make_interval(mins => v_minutes);
  return new;
end;
$function$;

revoke all on function public.support_get_sla_policies() from public, anon;
revoke all on function public.support_update_sla_policy(text,integer) from public, anon;
revoke all on function private.normalize_support_case_sla_deadline() from public, anon, authenticated;
grant execute on function public.support_get_sla_policies() to authenticated;
grant execute on function public.support_update_sla_policy(text,integer) to authenticated;
