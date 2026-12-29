\set ON_ERROR_STOP on
create schema if not exists private;
create or replace function private.has_platform_permission(p_permission text)
returns boolean language sql stable as $$
  select false
$$;
create or replace function public.admin_set_platform_staff(
  p_user_id uuid, p_permissions text[], p_is_active boolean default true
) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  v_allowed constant text[] := array[
    'reports.read','settings.read','transport.read'
  ]::text[];
begin
  if not (coalesce(p_permissions,array[]::text[]) <@ v_allowed) then
    raise exception 'Unsupported platform permission';
  end if;
  return '{}'::jsonb;
end
$$;
create or replace function public.admin_send_platform_notification(
  p_target_type text, p_user_id uuid, p_sector text, p_title text,
  p_body text, p_target_path text default '/', p_channels text[] default array['in_app']::text[]
) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if not coalesce(private.has_platform_permission('reports.read'),false) then
    raise exception 'Not authorized';
  end if;
  return '{}'::jsonb;
end
$$;
