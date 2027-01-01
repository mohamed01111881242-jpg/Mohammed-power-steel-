-- Tenant owner invitation acceptance.
-- Feature branch only. No production deployment.

begin;

create or replace function public.commercial_tenant_accept_owner_invitation(
  p_tenant_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_membership_id uuid;
begin
  if auth.uid() is null then
    raise exception 'authentication required' using errcode = '42501';
  end if;

  update commercial.tenant_memberships tm
  set membership_status = 'active',
      activated_at = now(),
      updated_at = now()
  where tm.tenant_id = p_tenant_id
    and tm.user_id = auth.uid()
    and tm.member_role = 'owner'
    and tm.membership_status = 'invited'
  returning tm.id into v_membership_id;

  if v_membership_id is null then
    raise exception 'no pending owner invitation for current user and tenant' using errcode = '42501';
  end if;

  update commercial.business_tenants t
  set status = 'active',
      updated_at = now()
  where t.id = p_tenant_id
    and t.status = 'pending'
    and exists (
      select 1
      from commercial.tenant_licenses l
      where l.tenant_id = t.id
        and l.status in ('trialing','active')
        and (l.starts_at is null or l.starts_at <= now())
        and (l.ends_at is null or l.ends_at > now()
          or (l.grace_ends_at is not null and l.grace_ends_at > now()))
    );
end;
$$;

revoke all on function public.commercial_tenant_accept_owner_invitation(uuid) from public, anon, authenticated;
grant execute on function public.commercial_tenant_accept_owner_invitation(uuid) to authenticated;

commit;
