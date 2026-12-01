grant update(read_at) on public.maaref_notifications to authenticated;
create policy maaref_notifications_update_own on public.maaref_notifications
for update to authenticated using ((select auth.uid())=user_id)
with check ((select auth.uid())=user_id);