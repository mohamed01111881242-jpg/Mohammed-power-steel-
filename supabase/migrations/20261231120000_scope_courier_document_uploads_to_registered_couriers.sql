-- Restrict company-courier document submission to actual courier staff.
-- A generic delivery-company membership must not be enough to submit courier
-- identity/vehicle documents or write into the courier application bucket.
begin;

drop policy if exists courier_application_documents_owner_insert
  on public.courier_application_documents;
create policy courier_application_documents_owner_insert
on public.courier_application_documents for insert to authenticated
with check (
  courier_user_id = (select auth.uid())
  and (
    (
      organization_id is null
      and exists (
        select 1
        from public.platform_courier_profiles p
        where p.user_id = (select auth.uid())
      )
    )
    or exists (
      select 1
      from public.memberships m
      join public.organizations o on o.id = m.organization_id
      join public.delivery_courier_profiles cp
        on cp.organization_id = m.organization_id
       and cp.courier_user_id = m.user_id
      where m.user_id = (select auth.uid())
        and m.organization_id = public.courier_application_documents.organization_id
        and m.member_role = 'staff'
        and o.account_type = 'delivery_company'
    )
  )
);

drop policy if exists courier_application_documents_storage_insert
  on storage.objects;
create policy courier_application_documents_storage_insert
on storage.objects for insert to authenticated
with check (
  bucket_id = 'courier-application-documents'
  and (storage.foldername(name))[1] = (select auth.uid())::text
  and (
    exists (
      select 1
      from public.platform_courier_profiles p
      where p.user_id = (select auth.uid())
    )
    or exists (
      select 1
      from public.memberships m
      join public.organizations o on o.id = m.organization_id
      join public.delivery_courier_profiles cp
        on cp.organization_id = m.organization_id
       and cp.courier_user_id = m.user_id
      where m.user_id = (select auth.uid())
        and m.member_role = 'staff'
        and o.account_type = 'delivery_company'
    )
  )
);

commit;
