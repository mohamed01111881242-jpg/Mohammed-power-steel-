-- Protect membership identity and role changes while preserving scoped team administration.
-- Company ownership transfer is deliberately excluded and requires a separate audited flow.
create or replace function private.guard_membership_role_identity_updates()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if new.id is distinct from old.id
     or new.organization_id is distinct from old.organization_id
     or new.user_id is distinct from old.user_id
     or new.member_role is distinct from old.member_role then
    if current_user not in ('postgres', 'service_role')
       and coalesce(auth.role(), '') <> 'service_role'
       and not coalesce(private.is_platform_admin(), false) then
      raise exception 'Membership identity and role changes require an authorized administration workflow'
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

-- A company owner can assign admin/manager/staff to another non-owner member.
-- A company admin can assign manager/staff only, and cannot manage owner/admin rows.
-- Ownership transfer is never performed by this RPC.
create or replace function public.set_organization_member_role(
  p_membership_id uuid,
  p_member_role text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_organization_id uuid;
  v_target_user_id uuid;
  v_target_role text;
  v_actor_role text;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  if p_member_role not in ('admin', 'manager', 'staff') then
    raise exception 'Unsupported member role; ownership changes require a separate transfer workflow'
      using errcode = '22023';
  end if;

  select m.organization_id, m.user_id, m.member_role
    into v_organization_id, v_target_user_id, v_target_role
  from public.memberships m
  where m.id = p_membership_id
  for update;

  if not found then
    raise exception 'Membership not found' using errcode = 'P0002';
  end if;

  if v_target_user_id = auth.uid() or v_target_role = 'owner' then
    raise exception 'You cannot change your own role or change an owner through this workflow'
      using errcode = '42501';
  end if;

  select m.member_role
    into v_actor_role
  from public.memberships m
  where m.organization_id = v_organization_id
    and m.user_id = auth.uid()
    and m.member_role in ('owner', 'admin')
  limit 1;

  if v_actor_role is null then
    raise exception 'Organization owner or admin permission required'
      using errcode = '42501';
  end if;

  if v_actor_role = 'admin'
     and (p_member_role = 'admin' or v_target_role in ('owner', 'admin')) then
    raise exception 'Organization admins may manage manager/staff members only'
      using errcode = '42501';
  end if;

  update public.memberships
  set member_role = p_member_role
  where id = p_membership_id;
end;
$$;

revoke all on function public.set_organization_member_role(uuid, text) from public, anon;
grant execute on function public.set_organization_member_role(uuid, text) to authenticated;
