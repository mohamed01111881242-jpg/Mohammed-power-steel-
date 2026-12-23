-- The one-time bootstrap code has already been consumed and the initial owner exists.
-- If the legacy bootstrap RPC exists in this schema lineage, remove client-facing execution.
-- Some documented baselines do not create this optional legacy RPC.
do $$
begin
  if to_regprocedure('public.claim_platform_admin(text)') is not null then
    execute 'revoke execute on function public.claim_platform_admin(text) from public, anon, authenticated';
  end if;
end;
$$;
