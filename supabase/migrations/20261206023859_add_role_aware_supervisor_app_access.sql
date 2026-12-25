
create or replace function public.get_my_platform_staff_access()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_permissions text[];
  v_active boolean;
  v_email text;
  v_name text;
  v_allowed constant text[] := array[
    'users.read','users.review','organizations.read','organizations.moderate',
    'requests.read','requests.review','subscriptions.read','subscriptions.manage',
    'finance.read','finance.manage','delivery.read','delivery.manage','ai.read','ai.manage',
    'reports.read','settings.read','transport.read','transport.manage','city.read','city.manage',
    'support.read','support.manage','safety.read','safety.manage','couriers.read','couriers.manage'
  ]::text[];
begin
  if v_uid is null then
    return jsonb_build_object('status','unauthenticated','permissions','[]'::jsonb);
  end if;

  select u.email::text, coalesce(p.full_name,'')
    into v_email, v_name
  from auth.users u
  left join public.profiles p on p.id=u.id
  where u.id=v_uid;

  if private.is_platform_admin() then
    return jsonb_build_object(
      'status','owner','user_id',v_uid,'email',v_email,'full_name',v_name,
      'permissions',to_jsonb(v_allowed)
    );
  end if;

  select s.permissions, s.is_active
    into v_permissions, v_active
  from public.platform_admin_staff s
  where s.user_id=v_uid;

  if not found then
    return jsonb_build_object(
      'status','pending','user_id',v_uid,'email',v_email,'full_name',v_name,
      'permissions','[]'::jsonb
    );
  end if;

  if not coalesce(v_active,false) then
    return jsonb_build_object(
      'status','inactive','user_id',v_uid,'email',v_email,'full_name',v_name,
      'permissions','[]'::jsonb
    );
  end if;

  return jsonb_build_object(
    'status','active','user_id',v_uid,'email',v_email,'full_name',v_name,
    'permissions',to_jsonb(coalesce(v_permissions,'{}'::text[]))
  );
end;
$function$;

revoke all on function public.get_my_platform_staff_access() from public, anon;
grant execute on function public.get_my_platform_staff_access() to authenticated;
