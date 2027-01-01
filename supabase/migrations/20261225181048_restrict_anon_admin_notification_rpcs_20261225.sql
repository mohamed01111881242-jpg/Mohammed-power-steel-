begin;
revoke all on function public.admin_list_notification_batches() from public, anon;
revoke all on function public.admin_search_notification_recipients(text) from public, anon;
revoke all on function public.admin_send_platform_notification(text, uuid, text, text, text, text, text[]) from public, anon;
grant execute on function public.admin_list_notification_batches() to authenticated, service_role;
grant execute on function public.admin_search_notification_recipients(text) to authenticated, service_role;
grant execute on function public.admin_send_platform_notification(text, uuid, text, text, text, text, text[]) to authenticated, service_role;
commit;