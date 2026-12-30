-- Fail closed when a platform feature key is missing or unknown.
-- Preserve the existing public function signature, invoker security, search_path, and grants.

alter table public.platform_feature_controls
  alter column enabled set default false;

create or replace function public.platform_feature_is_enabled(p_feature_key text)
returns boolean
language sql
stable
security invoker
set search_path = ''
as $$
  select case
    when p_feature_key = 'maintenance_mode'
      then coalesce(
        (select enabled
         from public.platform_feature_controls
         where feature_key = 'maintenance_mode'),
        false
      )
    when coalesce(
      (select enabled
       from public.platform_feature_controls
       where feature_key = 'maintenance_mode'),
      false
    )
      then false
    else coalesce(
      (select enabled
       from public.platform_feature_controls
       where feature_key = p_feature_key),
      false
    )
  end;
$$;
