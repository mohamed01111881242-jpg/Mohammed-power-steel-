-- Expose only the current user's permitted support queue SLA deadlines.
-- Earlier support migrations define this RPC with a different OUT row type.
-- Drop/recreate is required because PostgreSQL cannot replace a TABLE return type.
drop function if exists public.support_get_queue_sla_status();
create function public.support_get_queue_sla_status()
returns table(case_id uuid,sla_due_at timestamptz,escalation_notified_at timestamptz)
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
    select c.id,c.sla_due_at,c.escalation_notified_at
    from public.support_cases c
    where c.status not in ('resolved','closed')
      and c.sla_due_at is not null
      and (v_manager or c.assigned_to=auth.uid())
    order by c.sla_due_at asc;
end;
$function$;

revoke all on function public.support_get_queue_sla_status() from public, anon;
grant execute on function public.support_get_queue_sla_status() to authenticated;
