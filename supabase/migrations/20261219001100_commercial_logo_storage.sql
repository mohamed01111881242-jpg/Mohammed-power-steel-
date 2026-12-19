-- Private-to-upload, public-to-read company logo bucket.
-- Upload paths are tenant-scoped: <tenant_uuid>/logo.<png|jpg|webp>
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('commercial-logos','commercial-logos',true,2097152,array['image/png','image/jpeg','image/webp'])
on conflict(id) do update set public=true,file_size_limit=2097152,
  allowed_mime_types=array['image/png','image/jpeg','image/webp'];

drop policy if exists "commercial logo tenant upload" on storage.objects;
create policy "commercial logo tenant upload" on storage.objects
for insert to authenticated
with check (
  bucket_id='commercial-logos'
  and array_length(storage.foldername(name),1)=1
  and name in ('logo.png','logo.jpg','logo.webp')
  and (storage.foldername(name))[1] ~* '^[0-9a-f-]{36}$'
  and exists(
    select 1 from public.commercial_tenant_memberships m
    where m.tenant_id::text=(storage.foldername(name))[1]
      and m.user_id=auth.uid() and m.membership_status='active'
      and m.member_role in ('tenant_owner','company_admin')
  )
);

drop policy if exists "commercial logo tenant update" on storage.objects;
create policy "commercial logo tenant update" on storage.objects
for update to authenticated
using (
  bucket_id='commercial-logos'
  and array_length(storage.foldername(name),1)=1
  and name in ('logo.png','logo.jpg','logo.webp')
  and (storage.foldername(name))[1] ~* '^[0-9a-f-]{36}$'
  and exists(
    select 1 from public.commercial_tenant_memberships m
    where m.tenant_id::text=(storage.foldername(name))[1]
      and m.user_id=auth.uid() and m.membership_status='active'
      and m.member_role in ('tenant_owner','company_admin')
  )
)
with check (
  bucket_id='commercial-logos'
  and array_length(storage.foldername(name),1)=1
  and name in ('logo.png','logo.jpg','logo.webp')
  and (storage.foldername(name))[1] ~* '^[0-9a-f-]{36}$'
  and exists(
    select 1 from public.commercial_tenant_memberships m
    where m.tenant_id::text=(storage.foldername(name))[1]
      and m.user_id=auth.uid() and m.membership_status='active'
      and m.member_role in ('tenant_owner','company_admin')
  )
);

drop policy if exists "commercial logo tenant delete" on storage.objects;
create policy "commercial logo tenant delete" on storage.objects
for delete to authenticated
using (
  bucket_id='commercial-logos'
  and array_length(storage.foldername(name),1)=1
  and name in ('logo.png','logo.jpg','logo.webp')
  and (storage.foldername(name))[1] ~* '^[0-9a-f-]{36}$'
  and exists(
    select 1 from public.commercial_tenant_memberships m
    where m.tenant_id::text=(storage.foldername(name))[1]
      and m.user_id=auth.uid() and m.membership_status='active'
      and m.member_role in ('tenant_owner','company_admin')
  )
);
