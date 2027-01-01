-- Add explicit revocation to reseller product grants and owner-only revocation RPC.
-- Feature branch only.

begin;

alter table commercial.reseller_product_grants
  add column if not exists revoked_at timestamptz,
  add column if not exists revoked_by uuid references auth.users(id) on delete restrict,
  add column if not exists revocation_reason text;

alter table commercial.reseller_product_grants
  add constraint commercial_reseller_grant_revocation_pair_check
  check (
    (revoked_at is null and revoked_by is null)
    or (revoked_at is not null and revoked_by is not null)
  );

create index if not exists commercial_reseller_grants_effective_idx
  on commercial.reseller_product_grants(reseller_id, product_id, valid_from desc)
  where revoked_at is null;

create or replace function public.commercial_owner_revoke_reseller_product_grant(
  p_grant_id uuid,
  p_reason text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;

  update commercial.reseller_product_grants
  set revoked_at = now(),
      revoked_by = auth.uid(),
      revocation_reason = nullif(btrim(coalesce(p_reason,'')), '')
  where id = p_grant_id
    and revoked_at is null;

  if not found then
    raise exception 'active product grant not found' using errcode = '22023';
  end if;
end;
$$;

revoke all on function public.commercial_owner_revoke_reseller_product_grant(uuid,text) from public, anon, authenticated;
grant execute on function public.commercial_owner_revoke_reseller_product_grant(uuid,text) to authenticated;

commit;
