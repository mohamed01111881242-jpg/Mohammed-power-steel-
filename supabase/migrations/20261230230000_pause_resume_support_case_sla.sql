-- Pause support response SLA while a case is explicitly waiting, then resume
-- with the exact remaining time when an agent moves it back to active work.
alter table public.support_cases
  add column if not exists sla_remaining_seconds integer,
  add column if not exists sla_paused_at timestamptz,
  add column if not exists sla_total_paused_seconds bigint not null default 0;

alter table public.support_cases
  drop constraint if exists support_cases_sla_remaining_seconds_check;
alter table public.support_cases
  add constraint support_cases_sla_remaining_seconds_check
  check (sla_remaining_seconds is null or sla_remaining_seconds between 0 and 604800);

create or replace function private.apply_support_case_sla_pause_resume()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_waiting boolean;
  v_was_waiting boolean;
  v_remaining integer;
begin
  v_waiting := new.status in ('waiting_requester','waiting_internal');
  v_was_waiting := old.status in ('waiting_requester','waiting_internal');

  if v_waiting then
    if not v_was_waiting then
      v_remaining := case
        when old.sla_due_at is null then null
        else greatest(0,ceil(extract(epoch from (old.sla_due_at-now())))::integer)
      end;
      new.sla_remaining_seconds := v_remaining;
      new.sla_paused_at := now();
    else
      new.sla_remaining_seconds := old.sla_remaining_seconds;
      new.sla_paused_at := coalesce(old.sla_paused_at,now());
    end if;
    new.sla_due_at := null;
    return new;
  end if;

  if v_was_waiting then
    if old.sla_remaining_seconds is not null then
      new.sla_due_at := now()+make_interval(secs=>old.sla_remaining_seconds);
    elsif new.status not in ('resolved','closed') then
      select p.response_minutes*60 into v_remaining
      from public.support_sla_policies p
      where p.priority=coalesce(new.priority,'normal');
      new.sla_due_at := now()+make_interval(secs=>coalesce(v_remaining,
        case coalesce(new.priority,'normal') when 'urgent' then 300 when 'high' then 900 when 'low' then 3600 else 1800 end));
    else
      new.sla_due_at := null;
    end if;
    new.sla_remaining_seconds := null;
    new.sla_paused_at := null;
  elsif new.status in ('resolved','closed') then
    new.sla_due_at := null;
    new.sla_remaining_seconds := null;
    new.sla_paused_at := null;
  end if;

  return new;
end;
$function$;

revoke all on function private.apply_support_case_sla_pause_resume()
  from public, anon, authenticated;

-- PostgreSQL executes same-kind triggers alphabetically. The z-prefix deliberately
-- runs after the deadline-normalization trigger so a resumed deadline keeps its
-- remaining duration rather than being reset to the full priority allowance.
drop trigger if exists z_support_case_sla_pause_resume on public.support_cases;
create trigger z_support_case_sla_pause_resume
before update of status, sla_due_at on public.support_cases
for each row
when (old.status is distinct from new.status
   or old.sla_due_at is distinct from new.sla_due_at)
execute function private.apply_support_case_sla_pause_resume();

create or replace function private.audit_support_case_sla_state()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.status is distinct from new.status
     or old.sla_due_at is distinct from new.sla_due_at
     or old.sla_remaining_seconds is distinct from new.sla_remaining_seconds
     or old.sla_total_paused_seconds is distinct from new.sla_total_paused_seconds then
    if auth.uid() is not null then
      insert into public.platform_admin_audit_log(
        actor_user_id,action,entity_type,entity_id,details
      ) values (
        auth.uid(),
        'support.case.sla_state.update',
        'support_case',
        new.id,
        jsonb_build_object(
          'previous_status',old.status,
          'status',new.status,
          'previous_sla_due_at',old.sla_due_at,
          'sla_due_at',new.sla_due_at,
          'previous_remaining_seconds',old.sla_remaining_seconds,
          'remaining_seconds',new.sla_remaining_seconds,
          'previous_total_paused_seconds',old.sla_total_paused_seconds,
          'total_paused_seconds',new.sla_total_paused_seconds,
          'paused_at',new.sla_paused_at
        )
      );
    end if;
  end if;
  return new;
end;
$function$;

revoke all on function private.audit_support_case_sla_state()
  from public, anon, authenticated;
drop trigger if exists support_case_sla_state_audit on public.support_cases;
create trigger support_case_sla_state_audit
after update of status, sla_due_at, sla_remaining_seconds, sla_total_paused_seconds on public.support_cases
for each row execute function private.audit_support_case_sla_state();
