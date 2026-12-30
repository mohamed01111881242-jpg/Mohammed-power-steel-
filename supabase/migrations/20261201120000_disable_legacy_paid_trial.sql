-- The current subscription policy has no 14-day paid-plan trial.
-- Keep the legacy helper for historical compatibility, but prevent client execution.
revoke all on function public.start_organization_trial(uuid, text) from public;
revoke all on function public.start_organization_trial(uuid, text) from anon;
revoke all on function public.start_organization_trial(uuid, text) from authenticated;
