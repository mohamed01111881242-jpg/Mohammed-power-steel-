-- Prevent a courier from deleting an uploaded photo after it has been
-- attached to a submitted handoff proof. Unsubmitted uploads remain deletable
-- by their owner so failed uploads can be cleaned up.
drop policy if exists courier_handoff_proofs_delete on storage.objects;

create policy courier_handoff_proofs_delete
on storage.objects
for delete
to authenticated
using (
  bucket_id = 'courier-handoff-proofs'
  and (storage.foldername(name))[1] = (select auth.uid())::text
  and not exists (
    select 1
    from public.delivery_handoff_proofs p
    where p.proof_photo_url = objects.name
      and p.courier_user_id = (select auth.uid())
  )
);
