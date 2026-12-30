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
    from public.service_requests r
    where r.id = offers.request_id
      and r.status = 'open'
      and r.organization_id <> offers.provider_organization_id
      and (
        r.targeted_provider_organization_id is null
        or r.targeted_provider_organization_id = offers.provider_organization_id
      )
  )
);

-- Ensures requests explicitly assigned to one provider (for example, a
-- customer's food order sent to a selected restaurant) cannot receive offers
-- from unrelated organizations. Untargeted marketplace requests remain open
-- to all otherwise eligible provider organizations.
