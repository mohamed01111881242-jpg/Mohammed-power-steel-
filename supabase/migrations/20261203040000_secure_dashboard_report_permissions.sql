-- Keep delivery assignment rows private while allowing the scoped dashboard RPC
-- to calculate metrics under its explicit owner/member/courier authorization checks.
alter function public.get_maaref_dashboard_report(uuid) security definer;
alter function public.get_maaref_dashboard_report(uuid) set search_path = '';
revoke all on function public.get_maaref_dashboard_report(uuid) from public, anon;
grant execute on function public.get_maaref_dashboard_report(uuid) to authenticated;