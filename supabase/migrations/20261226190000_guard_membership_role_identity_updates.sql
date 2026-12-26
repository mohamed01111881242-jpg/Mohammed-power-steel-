-- Prevent authenticated organization members from changing membership identity or role directly.
-- Authorized platform administration remains available through the SECURITY DEFINER admin workflow.
create or replace function private.guard_membership_role_identity_updates()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.id is distinct from old.id
     or new.organization_id is distinct from old.organization_id
     or new.user_id is distinct from old.user_id
     or new.member_role is distinct from old.member_role then
    if coalesce(auth.role(), '') <> 'service_role'
       and not coalesce(private.is_platform_admin(), false) then
      raise exception 'Membership identity and role changes require an authorized platform administration workflow'
        using errcode = '42501';
    end if;
  end if;

  return new;
end;
$$;

revoke all on function private.guard_membership_role_identity_updates() from public, anon, authenticated;

drop trigger if exists guard_membership_role_identity_updates on public.memberships;
create trigger guard_membership_role_identity_updates
before update of id, organization_id, user_id, member_role
on public.memberships
for each row
execute function private.guard_membership_role_identity_updates();
