create or replace function private.guard_marketplace_product_moderation()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if not private.is_platform_admin() then
    if new.moderation_note is distinct from old.moderation_note then
      raise exception 'Only platform administrators can change moderation notes';
    end if;
    if new.status is distinct from old.status
       and not (old.status = 'rejected' and new.status = 'pending') then
      raise exception 'Product status changes require platform moderation';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function private.guard_marketplace_product_moderation() from public, anon;
grant execute on function private.guard_marketplace_product_moderation() to authenticated, service_role;
drop trigger if exists guard_marketplace_product_moderation on public.marketplace_products;
create trigger guard_marketplace_product_moderation
before update on public.marketplace_products
for each row execute function private.guard_marketplace_product_moderation();
drop policy if exists marketplace_products_org_update on public.marketplace_products;
create policy marketplace_products_org_update on public.marketplace_products
for update to authenticated
using (private.has_org_role(organization_id, array['owner','admin','manager']::text[]))
with check (
  private.has_org_role(organization_id, array['owner','admin','manager']::text[])
  and status in ('draft','pending','active','rejected','paused')
);
