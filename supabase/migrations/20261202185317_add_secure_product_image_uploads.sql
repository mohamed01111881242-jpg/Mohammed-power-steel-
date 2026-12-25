insert into storage.buckets (id,name,public,file_size_limit,allowed_mime_types)
values ('marketplace-product-images','marketplace-product-images',true,5242880,array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public=true,file_size_limit=5242880,allowed_mime_types=array['image/jpeg','image/png','image/webp'];
drop policy if exists marketplace_product_images_public_read on storage.objects;
create policy marketplace_product_images_public_read on storage.objects
for select to anon, authenticated
using (bucket_id='marketplace-product-images');
drop policy if exists marketplace_product_images_org_upload on storage.objects;
create policy marketplace_product_images_org_upload on storage.objects
for insert to authenticated
with check (
 bucket_id='marketplace-product-images'
 and (storage.foldername(name))[1] is not null
 and private.has_org_role(((storage.foldername(name))[1])::uuid,array['owner','admin','manager']::text[])
);
drop policy if exists marketplace_product_images_org_update on storage.objects;
create policy marketplace_product_images_org_update on storage.objects
for update to authenticated
using (
 bucket_id='marketplace-product-images'
 and (storage.foldername(name))[1] is not null
 and private.has_org_role(((storage.foldername(name))[1])::uuid,array['owner','admin','manager']::text[])
)
with check (
 bucket_id='marketplace-product-images'
 and (storage.foldername(name))[1] is not null
 and private.has_org_role(((storage.foldername(name))[1])::uuid,array['owner','admin','manager']::text[])
);
drop policy if exists marketplace_product_images_org_delete on storage.objects;
create policy marketplace_product_images_org_delete on storage.objects
for delete to authenticated
using (
 bucket_id='marketplace-product-images'
 and (storage.foldername(name))[1] is not null
 and private.has_org_role(((storage.foldername(name))[1])::uuid,array['owner','admin']::text[])
);
