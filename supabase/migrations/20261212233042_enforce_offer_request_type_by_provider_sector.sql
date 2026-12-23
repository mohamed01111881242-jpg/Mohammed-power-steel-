-- Keep provider offer insertion aligned with the sector-specific request matcher.
-- Restaurants may offer only on food orders; delivery companies only on delivery
-- requests; other provider sectors cannot offer on food or delivery requests.
drop policy if exists offer_insert_provider_member on public.offers;
create policy offer_insert_provider_member
on public.offers
for insert
to authenticated
with check (
  created_by = (select auth.uid())
  and private.is_org_member(provider_organization_id)
  and exists (
    select 1
    from public.organizations provider_org
    where provider_org.id = offers.provider_organization_id
      and provider_org.account_type = any(array[
        'company','contractor','workshop','factory','professional',
        'supplier','restaurant','delivery_company'
      ])
      and exists (
        select 1
        from public.service_requests r
        where r.id = offers.request_id
          and r.status = 'open'
          and r.organization_id <> offers.provider_organization_id
          and (r.targeted_provider_organization_id is null
               or r.targeted_provider_organization_id = offers.provider_organization_id)
          and (
            (provider_org.account_type = 'restaurant' and r.request_type = 'food_order')
            or (provider_org.account_type = 'delivery_company' and r.request_type = 'delivery')
            or (
              provider_org.account_type not in ('restaurant','delivery_company')
              and r.request_type not in ('food_order','delivery')
            )
          )
      )
  )
);
