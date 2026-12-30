-- Draft only. Test against an isolated replay database before any rollout.
-- Keep the server-side schedule/leave enforcement while clearing stale coordinates
-- whenever the courier explicitly becomes unavailable.
create or replace function public.set_platform_courier_presence(
 p_is_available boolean,p_latitude double precision,p_longitude double precision,
 p_city text,p_location_permission text default 'granted'
) returns jsonb language plpgsql security definer set search_path=''
as $fn$
declare v_user uuid := (select auth.uid()); v_approval text;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select approval_status into v_approval from public.platform_courier_profiles where user_id=v_user;
 if v_approval is distinct from 'approved' then raise exception 'حساب المندوب الحر يحتاج اعتماد الإدارة أولاً' using errcode='42501'; end if;
 if p_location_permission not in ('unknown','granted','denied','disabled') then raise exception 'Invalid location permission'; end if;
 if p_is_available and (p_latitude is null or p_longitude is null or p_location_permission<>'granted') then
   raise exception 'يجب تفعيل الموقع ومنح الإذن قبل استقبال المهام';
 end if;
 if p_is_available and not public.is_platform_courier_scheduled_now(v_user) then raise exception 'خارج ساعات العمل المحددة لك حاليًا'; end if;
 if p_is_available and exists(select 1 from public.platform_courier_leave_requests l where l.courier_user_id=v_user
   and l.status='approved' and l.starts_at<=now() and l.ends_at>now()) then raise exception 'لديك إجازة أو إيقاف معتمد نشط'; end if;
 insert into public.platform_courier_presence(user_id,is_available,current_latitude,current_longitude,current_city,location_permission,last_seen_at,updated_at)
 values(v_user,p_is_available,p_latitude,p_longitude,nullif(trim(p_city),''),p_location_permission,now(),now())
 on conflict(user_id) do update set
  is_available=excluded.is_available,
  current_latitude=case when excluded.is_available then excluded.current_latitude else null end,
  current_longitude=case when excluded.is_available then excluded.current_longitude else null end,
  current_city=case when excluded.is_available then coalesce(excluded.current_city,public.platform_courier_presence.current_city) else null end,
  location_permission=excluded.location_permission,last_seen_at=now(),updated_at=now();
 return jsonb_build_object('available',p_is_available,'last_seen_at',now());
end;
$fn$;
