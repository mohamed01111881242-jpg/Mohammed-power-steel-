-- Run after the disposable sports fixture has created platform_admins and bookings.
-- Verifies the new RPC is admin-only and does not require enabling production data paths.
begin;
do $$
declare
 v_admin uuid;
 v_non_admin uuid;
begin
 select user_id into v_admin from public.platform_admins order by user_id limit 1;
 if v_admin is null then raise exception 'sports admin fixture is required'; end if;
 perform set_config('request.jwt.claim.sub',v_admin::text,true);
 perform set_config('request.jwt.claim.role','authenticated',true);
 if not exists(select 1 from public.sports_admin_list_bookings()) then
  raise exception 'admin booking queue should expose fixture bookings';
 end if;
 select id into v_non_admin from auth.users where id<>v_admin order by created_at limit 1;
 if v_non_admin is not null then
  perform set_config('request.jwt.claim.sub',v_non_admin::text,true);
  begin
   perform * from public.sports_admin_list_bookings();
   raise exception 'non-admin unexpectedly read platform booking queue';
  exception when insufficient_privilege then null;
  end;
 end if;
end;
$$;
rollback;
