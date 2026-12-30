-- The one-time bootstrap code has already been consumed and the initial owner exists.
-- Remove client-facing execution so authenticated users cannot probe the bootstrap RPC.
revoke execute on function public.claim_platform_admin(text) from public, anon, authenticated;
