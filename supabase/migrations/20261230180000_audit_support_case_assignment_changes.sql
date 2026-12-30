-- Mirror support assignment history into the platform-wide immutable audit trail.
create or replace function private.capture_support_assignment_audit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  insert into public.platform_admin_audit_log (
    actor_user_id, action, entity_type, entity_id, details
  ) values (
    new.actor_user_id,
    'support.case.' || new.action,
    'support_case',
    new.case_id,
    jsonb_build_object(
      'from_user_id', new.from_user_id,
      'to_user_id', new.to_user_id,
      'assignment_action', new.action,
      'reason', new.reason,
      'recorded_at', new.created_at
    )
  );
  return new;
end;
$function$;

revoke all on function private.capture_support_assignment_audit()
  from public, anon, authenticated;

drop trigger if exists support_assignment_platform_audit
  on public.support_case_assignment_history;
create trigger support_assignment_platform_audit
after insert on public.support_case_assignment_history
for each row
execute function private.capture_support_assignment_audit();
