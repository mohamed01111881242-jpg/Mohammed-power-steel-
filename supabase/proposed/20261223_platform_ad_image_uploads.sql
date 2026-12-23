-- Proposed only: do not apply to production until the platform-ad upload flow is reviewed.
-- Reuses the existing public marketplace-product-images bucket without enabling object listing.
create policy "platform_ads_admin_image_upload"
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'marketplace-product-images'
  and (storage.foldername(name))[1] = 'platform'
  and (storage.foldername(name))[2] = (select auth.uid())::text
  and private.is_platform_admin()
);

create policy "platform_ads_admin_image_delete"
on storage.objects
for delete
to authenticated
using (
  bucket_id = 'marketplace-product-images'
  and (storage.foldername(name))[1] = 'platform'
  and (storage.foldername(name))[2] = (select auth.uid())::text
  and private.is_platform_admin()
);
