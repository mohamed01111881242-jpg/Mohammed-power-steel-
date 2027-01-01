-- Disposable regression for the separate sports-community feature gate.
-- All fixtures and feature toggles are rolled back.
begin;

insert into auth.users(id,aud,role,email,encrypted_password,created_at,updated_at)
values
 ('b1000000-0000-4000-8000-000000000001','authenticated','authenticated','sports-community-user@example.invalid','',now(),now()),
 ('b1000000-0000-4000-8000-000000000002','authenticated','authenticated','sports-community-admin@example.invalid','',now(),now())
on conflict (id) do nothing;

insert into public.platform_admins(user_id)
values ('b1000000-0000-4000-8000-000000000002')
on conflict (user_id) do nothing;

insert into public.platform_feature_controls(feature_key,enabled,message)
values ('sports_community',false,'Disposable feature-gate test')
on conflict (feature_key) do update set enabled=false;

-- The public/community RPC must fail closed while disabled, and a normal
-- authenticated user must not be able to change the switch.
set local role authenticated;
select set_config('request.jwt.claim.sub','b1000000-0000-4000-8000-000000000001',true);
do $non_admin$
begin
  if public.platform_feature_is_enabled('sports_community') then
    raise exception 'TEST_FAILURE: sports_community must default to disabled';
  end if;
  begin
    perform public.sports_admin_set_community_enabled(true);
    raise exception 'TEST_FAILURE: non-admin enabled sports_community';
  exception when insufficient_privilege then
    null;
  end;
  begin
    perform * from public.sports_community_list_competitions(null,null);
    raise exception 'TEST_FAILURE: community listing succeeded while disabled';
  exception when sqlstate '55000' then
    null;
  end;
end;
$non_admin$;

-- Only a platform administrator may enable/disable the separate sector.
select set_config('request.jwt.claim.sub','b1000000-0000-4000-8000-000000000002',true);
select public.sports_admin_set_community_enabled(true);
do $admin_enabled$
begin
  if not public.platform_feature_is_enabled('sports_community') then
    raise exception 'TEST_FAILURE: platform admin could not enable sports_community';
  end if;
end;
$admin_enabled$;
select public.sports_admin_set_community_enabled(false);
do $admin_disabled$
begin
  if public.platform_feature_is_enabled('sports_community') then
    raise exception 'TEST_FAILURE: platform admin could not disable sports_community';
  end if;
end;
$admin_disabled$;

reset role;
rollback;
