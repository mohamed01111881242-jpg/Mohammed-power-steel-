-- Keep direct Data API access read-only for the platform owner; writes occur in guarded server functions.
revoke all on table public.platform_admin_audit_log from public, anon, authenticated;
grant select on table public.platform_admin_audit_log to authenticated;

-- Make the platform audit trail append-only, including for privileged API roles.
create or replace function private.reject_platform_admin_audit_mutation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  raise exception 'platform_admin_audit_log is append-only'
    using errcode = '42501';
end;
$function$;

revoke all on function private.reject_platform_admin_audit_mutation()
  from public, anon, authenticated;

drop trigger if exists platform_admin_audit_no_update_delete
  on public.platform_admin_audit_log;
create trigger platform_admin_audit_no_update_delete
before update or delete on public.platform_admin_audit_log
for each row
execute function private.reject_platform_admin_audit_mutation();

drop trigger if exists platform_admin_audit_no_truncate
  on public.platform_admin_audit_log;
create trigger platform_admin_audit_no_truncate
before truncate on public.platform_admin_audit_log
for each statement
execute function private.reject_platform_admin_audit_mutation();
