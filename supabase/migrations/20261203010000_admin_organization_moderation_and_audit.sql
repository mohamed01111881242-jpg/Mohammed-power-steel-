-- Owner-only organization moderation and immutable audit trail.
create table if not exists public.platform_admin_audit_log (
  id uuid primary key default gen_random_uuid(),
  actor_user_id uuid not null references auth.users(id),
  action text not null,
  entity_type text not null,
  entity_id uuid,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
alter table public.platform_admin_audit_log enable row level security;
revoke all on public.platform_admin_audit_log from anon, authenticated;
grant select on public.platform_admin_audit_log to authenticated;
drop policy if exists platform_admin_audit_read on public.platform_admin_audit_log;
create policy platform_admin_audit_read on public.platform_admin_audit_log
for select to authenticated using (private.is_platform_admin());

create or replace function public.admin_set_organization_moderation(
  p_organization_id uuid,
  p_is_listed boolean,
  p_is_verified boolean,
  p_note text default null
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_org public.organizations%rowtype;
begin
  if (select auth.uid()) is null or not private.is_platform_admin() then
    raise exception 'Platform administrator access required';
  end if;
  if p_organization_id is null or p_is_listed is null or p_is_verified is null then
    raise exception 'Organization and moderation decisions are required';
  end if;
  select * into v_org from public.organizations
   where id = p_organization_id for update;
  if not found then raise exception 'Organization not found'; end if;

  update public.organizations
     set is_listed = p_is_listed,
         is_verified = p_is_verified,
         updated_at = now()
   where id = p_organization_id;

  insert into public.platform_admin_audit_log
    (actor_user_id, action, entity_type, entity_id, details)
  values (
    auth.uid(), 'organization_moderation', 'organization', p_organization_id,
    jsonb_build_object(
      'organization_name', v_org.name,
      'previous_is_listed', v_org.is_listed,
      'previous_is_verified', v_org.is_verified,
      'is_listed', p_is_listed,
      'is_verified', p_is_verified,
      'note', left(coalesce(p_note, ''), 500)
    )
  );
  return jsonb_build_object(
    'id', p_organization_id,
    'is_listed', p_is_listed,
    'is_verified', p_is_verified
  );
end;
$function$;
revoke all on function public.admin_set_organization_moderation(uuid, boolean, boolean, text) from public, anon;
grant execute on function public.admin_set_organization_moderation(uuid, boolean, boolean, text) to authenticated;
