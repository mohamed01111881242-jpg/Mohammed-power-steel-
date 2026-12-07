-- Expose a narrowly scoped owner-check RPC for the AI workforce Edge Function.
-- The underlying private helper verifies both the immutable owner email and owner row.
create or replace function public.is_platform_owner()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select private.is_platform_admin();
$function$;

revoke all on function public.is_platform_owner() from public, anon;
grant execute on function public.is_platform_owner() to authenticated;

comment on function public.is_platform_owner() is
  'Returns true only for the immutable platform owner; used by the authenticated AI workforce Edge Function.';
