-- Re-apply department authorization after the later SLA queue migration.
-- 20261230231000 recreated this RPC and must retain the current department scope.
create or replace function public.support_get_queue_sla_status()
returns table(
  case_id uuid,
  sla_due_at timestamptz,
  escalation_notified_at timestamptz,
  sla_remaining_seconds integer,
  sla_paused_at timestamptz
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
      and (v_manager or (
        c.assigned_to=auth.uid()
        and private.is_support_agent_for_department(auth.uid(),c.department)
      ))
    order by c.sla_due_at asc nulls last;
end;
$function$;

revoke all on function public.support_get_queue_sla_status() from public, anon;
grant execute on function public.support_get_queue_sla_status() to authenticated;
