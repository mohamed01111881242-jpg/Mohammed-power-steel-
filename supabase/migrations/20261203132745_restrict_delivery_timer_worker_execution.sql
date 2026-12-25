revoke all on function public.process_expired_delivery_dispatches() from public, anon, authenticated;
grant execute on function public.process_expired_delivery_dispatches() to postgres, service_role;