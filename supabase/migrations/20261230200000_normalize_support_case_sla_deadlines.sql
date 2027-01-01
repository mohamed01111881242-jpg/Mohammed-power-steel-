-- Keep every support SLA deadline consistent with the ticket's priority.
-- The existing create/transfer/reply RPCs historically used different minute values.
-- This guard normalizes only newly assigned non-null deadlines; clearing a deadline
-- (for closed tickets or released assignments) and escalation of an overdue ticket
-- retain their existing behavior.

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

  v_minutes := case coalesce(new.priority, 'normal')
    when 'urgent' then 5
    when 'high' then 15
    when 'low' then 60
    else 30
  end;

  new.sla_due_at := now() + make_interval(mins => v_minutes);
  return new;
end;
$function$;

revoke all on function private.normalize_support_case_sla_deadline()
  from public, anon, authenticated;

drop trigger if exists support_cases_normalize_sla_deadline
  on public.support_cases;
create trigger support_cases_normalize_sla_deadline
before insert or update of sla_due_at on public.support_cases
for each row
execute function private.normalize_support_case_sla_deadline();
