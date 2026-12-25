-- Proposal only: remove anonymous execution from administrative notification RPCs.
-- Keep authenticated and service_role execution. Internal authorization checks remain required.
-- The public tenant storefront is intentionally excluded.
-- Do not apply to production until the staff permission model and client compatibility are reviewed.

begin;

revoke all on function public.admin_list_notification_batches() from public, anon;
revoke all on function public.admin_search_notification_recipients(text) from public, anon;
revoke all on function public.admin_send_platform_notification(text, uuid, text, text, text, text, text[]) from public, anon;

-- Preserve the signed-in caller paths and service-role automation paths.
grant execute on function public.admin_list_notification_batches() to authenticated, service_role;
grant execute on function public.admin_search_notification_recipients(text) to authenticated, service_role;
grant execute on function public.admin_send_platform_notification(text, uuid, text, text, text, text, text[]) to authenticated, service_role;

commit;
