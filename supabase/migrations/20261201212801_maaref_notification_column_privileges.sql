revoke insert, update, delete on public.maaref_notifications from authenticated;
grant update(read_at) on public.maaref_notifications to authenticated;