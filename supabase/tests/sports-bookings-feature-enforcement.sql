-- Run only after the complete disposable migration replay.
-- All fixtures and mutations are rolled back; never run against production.
begin;

-- Keep the customer-facing visibility switch independent from the booking switch.
insert into public.platform_feature_controls(feature_key,enabled,message)
values ('sector_sports_visible',false,'Test fixture: sports hidden')
on conflict (feature_key) do update set enabled=false, message=excluded.message;

-- Deterministic isolated users and facility fixtures.
insert into auth.users(id,aud,role,email,encrypted_password,created_at,updated_at)
values
 ('a1000000-0000-4000-8000-000000000001','authenticated','authenticated','sports-owner-fixture@example.invalid','',now(),now()),
 ('a1000000-0000-4000-8000-000000000002','authenticated','authenticated','sports-customer-fixture@example.invalid','',now(),now()),
 ('a1000000-0000-4000-8000-000000000003','authenticated','authenticated','sports-admin-fixture@example.invalid','',now(),now())
on conflict (id) do nothing;

insert into public.platform_admins(user_id)
values ('a1000000-0000-4000-8000-000000000003')
on conflict (user_id) do nothing;

-- Facility creation must be attributed to its owner; approval must use the
-- platform-admin RPC, matching the production authorization contract.
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000001',true);
insert into public.sports_facilities(id,owner_user_id,name,address,city,is_active,is_approved)
values ('a2000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000001','Feature Gate Test Facility','123 Test Street','Cairo',true,false);
set local role authenticated;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000003',true);
select public.sports_admin_set_facility_approval('a2000000-0000-4000-8000-000000000001',true);
reset role;
select set_config('request.jwt.claim.sub','',true);
insert into public.sports_courts(id,facility_id,name,sport_type)
values ('a3000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000001','Feature Gate Test Court','football');
insert into public.sports_court_hours(court_id,weekday,opens_at,closes_at,is_closed)
values ('a3000000-0000-4000-8000-000000000001',extract(dow from current_date+1)::smallint,'00:00','23:59',false);
insert into public.sports_court_pricing(court_id,weekday,starts_at,ends_at,duration_minutes,price)
values ('a3000000-0000-4000-8000-000000000001',extract(dow from current_date+1)::smallint,'00:00','23:59',30,100);

-- The sector must start disabled and direct booking inserts must be rejected.
do $disabled_insert$
declare v_slots integer;
begin
  if public.platform_feature_is_enabled('sports_bookings') then
    raise exception 'TEST_FAILURE: sports_bookings must start disabled';
  end if;
  select count(*) into v_slots from public.sports_get_court_availability(
    'a3000000-0000-4000-8000-000000000001',current_date+1);
  if v_slots <> 0 then
    raise exception 'TEST_FAILURE: availability was returned while feature disabled';
  end if;
  begin
    insert into public.sports_bookings(id,court_id,customer_user_id,starts_at,ends_at,amount,status)
    values ('a4000000-0000-4000-8000-000000000001','a3000000-0000-4000-8000-000000000001',
      'a1000000-0000-4000-8000-000000000002',now()+interval '2 days',now()+interval '2 days 1 hour',100,'requested');
    raise exception 'TEST_FAILURE: booking insert unexpectedly succeeded while feature disabled';
  exception when sqlstate '55000' then
    null;
  end;
end;
$disabled_insert$;

-- A disabled sector must hide public discovery from anonymous visitors.
set local role anon;
select set_config('request.jwt.claim.sub','',true);
do $public_hidden$
declare v_facilities integer; v_courts integer; v_hours integer; v_prices integer;
begin
  select count(*) into v_facilities from public.sports_facilities
    where id='a2000000-0000-4000-8000-000000000001';
  select count(*) into v_courts from public.sports_courts
    where id='a3000000-0000-4000-8000-000000000001';
  select count(*) into v_hours from public.sports_court_hours
    where court_id='a3000000-0000-4000-8000-000000000001';
  select count(*) into v_prices from public.sports_court_pricing
    where court_id='a3000000-0000-4000-8000-000000000001';
  if v_facilities<>0 or v_courts<>0 or v_hours<>0 or v_prices<>0 then
    raise exception 'TEST_FAILURE: disabled sports sector leaked public facility, court, hours, or pricing discovery';
  end if;
end;
$public_hidden$;
reset role;

-- Authenticated customers must be hidden too; only the facility owner/admin may
-- retain setup visibility while the sector is disabled.
set local role authenticated;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000002',true);
do $customer_hidden$
declare v_facilities integer; v_courts integer; v_hours integer; v_prices integer;
begin
  select count(*) into v_facilities from public.sports_facilities
    where id='a2000000-0000-4000-8000-000000000001';
  select count(*) into v_courts from public.sports_courts
    where id='a3000000-0000-4000-8000-000000000001';
  select count(*) into v_hours from public.sports_court_hours
    where court_id='a3000000-0000-4000-8000-000000000001';
  select count(*) into v_prices from public.sports_court_pricing
    where court_id='a3000000-0000-4000-8000-000000000001';
  if v_facilities<>0 or v_courts<>0 or v_hours<>0 or v_prices<>0 then
    raise exception 'TEST_FAILURE: authenticated customer can discover sports data while the sector is disabled';
  end if;
end;
$customer_hidden$;
reset role;

-- The facility owner must retain access to their own setup while public booking
-- discovery is disabled.
set local role authenticated;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000001',true);
do $owner_setup_visible$
declare v_facilities integer; v_courts integer; v_hours integer; v_prices integer;
begin
  select count(*) into v_facilities from public.sports_facilities
    where id='a2000000-0000-4000-8000-000000000001';
  select count(*) into v_courts from public.sports_courts
    where id='a3000000-0000-4000-8000-000000000001';
  select count(*) into v_hours from public.sports_court_hours
    where court_id='a3000000-0000-4000-8000-000000000001';
  select count(*) into v_prices from public.sports_court_pricing
    where court_id='a3000000-0000-4000-8000-000000000001';
  if v_facilities<>1 or v_courts<>1 or v_hours<>1 or v_prices<>1 then
    raise exception 'TEST_FAILURE: facility owner lost access to their own setup while sports sector is disabled';
  end if;
end;
$owner_setup_visible$;
reset role;

-- Platform administrators retain their review path while public discovery is off.
set local role authenticated;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000003',true);
do $admin_setup_visible$
declare v_facilities integer;
begin
  select count(*) into v_facilities from public.sports_facilities
    where id='a2000000-0000-4000-8000-000000000001';
  if v_facilities<>1 then
    raise exception 'TEST_FAILURE: platform admin lost facility review access while sports sector is disabled';
  end if;
end;
$admin_setup_visible$;
reset role;

-- Enabling the feature allows a booking to be created; the booking trigger is
-- the final server-side guard, independent of the caller's RPC path.
update public.platform_feature_controls set enabled=true where feature_key='sports_bookings';

-- Missing visibility configuration must fail closed even when booking operations are enabled.
delete from public.platform_feature_controls where feature_key='sector_sports_visible';
do $missing_visibility_switch$
declare v_slots integer;
begin
  select count(*) into v_slots from public.sports_get_court_availability(
    'a3000000-0000-4000-8000-000000000001',current_date+1);
  if v_slots<>0 then raise exception 'TEST_FAILURE: missing visibility key did not fail closed for availability'; end if;
  begin
    insert into public.sports_bookings(id,court_id,customer_user_id,starts_at,ends_at,amount,status)
    values ('a4000000-0000-4000-8000-000000000005','a3000000-0000-4000-8000-000000000001',
      'a1000000-0000-4000-8000-000000000002',now()+interval '6 days',now()+interval '6 days 1 hour',100,'requested');
    raise exception 'TEST_FAILURE: booking insert succeeded without a visibility key';
  exception when sqlstate '55000' then null;
  end;
end;
$missing_visibility_switch$;
set local role anon;
select set_config('request.jwt.claim.sub','',true);
do $missing_visibility_public$
declare v_facilities integer;
begin
  select count(*) into v_facilities from public.sports_facilities
  where id='a2000000-0000-4000-8000-000000000001';
  if v_facilities<>0 then raise exception 'TEST_FAILURE: public discovery was visible with missing visibility key'; end if;
end;
$missing_visibility_public$;
reset role;
insert into public.platform_feature_controls(feature_key,enabled,message)
values ('sector_sports_visible',false,'Test fixture: sports hidden after missing-key check')
on conflict (feature_key) do update set enabled=false, message=excluded.message;

-- Booking operations alone must not expose sports while the customer sector is hidden.
do $visibility_switch_required$
declare v_slots integer; v_facilities integer;
begin
  if public.platform_feature_is_enabled('sports_bookings') is not true
    or public.platform_feature_is_enabled('sector_sports_visible') is not false then
    raise exception 'TEST_FAILURE: independent sports switches are not in the expected state';
  end if;
  select count(*) into v_slots from public.sports_get_court_availability(
    'a3000000-0000-4000-8000-000000000001',current_date+1);
  if v_slots<>0 then raise exception 'TEST_FAILURE: availability exposed while sector visibility is off'; end if;
  begin
    insert into public.sports_bookings(id,court_id,customer_user_id,starts_at,ends_at,amount,status)
    values ('a4000000-0000-4000-8000-000000000004','a3000000-0000-4000-8000-000000000001',
      'a1000000-0000-4000-8000-000000000002',now()+interval '5 days',now()+interval '5 days 1 hour',100,'requested');
    raise exception 'TEST_FAILURE: booking insert succeeded while sector visibility is off';
  exception when sqlstate '55000' then null;
  end;
end;
$visibility_switch_required$;

set local role anon;
select set_config('request.jwt.claim.sub','',true);
do $visibility_switch_public$
declare v_facilities integer;
begin
  select count(*) into v_facilities from public.sports_facilities
  where id='a2000000-0000-4000-8000-000000000001';
  if v_facilities<>0 then raise exception 'TEST_FAILURE: anonymous discovery bypassed sector visibility switch'; end if;
end;
$visibility_switch_public$;
reset role;

update public.platform_feature_controls set enabled=true where feature_key='sector_sports_visible';
do $enabled_availability$
declare v_slots integer;
begin
  select count(*) into v_slots from public.sports_get_court_availability(
    'a3000000-0000-4000-8000-000000000001',current_date+1);
  if v_slots = 0 then
    raise exception 'TEST_FAILURE: availability did not return after explicit enable';
  end if;
end;
$enabled_availability$;

-- Public discovery becomes visible only after the explicit feature enable.
set local role anon;
select set_config('request.jwt.claim.sub','',true);
do $public_visible$
declare v_facilities integer; v_courts integer; v_hours integer; v_prices integer;
begin
  select count(*) into v_facilities from public.sports_facilities
    where id='a2000000-0000-4000-8000-000000000001';
  select count(*) into v_courts from public.sports_courts
    where id='a3000000-0000-4000-8000-000000000001';
  select count(*) into v_hours from public.sports_court_hours
    where court_id='a3000000-0000-4000-8000-000000000001';
  select count(*) into v_prices from public.sports_court_pricing
    where court_id='a3000000-0000-4000-8000-000000000001';
  if v_facilities<>1 or v_courts<>1 or v_hours<>1 or v_prices<>1 then
    raise exception 'TEST_FAILURE: enabled sports sector did not expose the approved facility discovery data';
  end if;
end;
$public_visible$;
reset role;

set local role authenticated;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000002',true);
do $customer_visible$
declare v_facilities integer; v_courts integer; v_hours integer; v_prices integer;
begin
  select count(*) into v_facilities from public.sports_facilities
    where id='a2000000-0000-4000-8000-000000000001';
  select count(*) into v_courts from public.sports_courts
    where id='a3000000-0000-4000-8000-000000000001';
  select count(*) into v_hours from public.sports_court_hours
    where court_id='a3000000-0000-4000-8000-000000000001';
  select count(*) into v_prices from public.sports_court_pricing
    where court_id='a3000000-0000-4000-8000-000000000001';
  if v_facilities<>1 or v_courts<>1 or v_hours<>1 or v_prices<>1 then
    raise exception 'TEST_FAILURE: authenticated customer cannot discover approved sports data after explicit enable';
  end if;
end;
$customer_visible$;
reset role;

insert into public.sports_bookings(id,court_id,customer_user_id,starts_at,ends_at,amount,customer_name,customer_phone,status)
values
 ('a4000000-0000-4000-8000-000000000002','a3000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000002',now()+interval '3 days',now()+interval '3 days 1 hour',100,'Feature Test Player','01012345678','support_review'),
 ('a4000000-0000-4000-8000-000000000003','a3000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000002',now()+interval '4 days',now()+interval '4 days 1 hour',100,'Feature Test Player Two','01012345679','support_review');

-- Support must confirm the player before the facility owner can decide.
set local role authenticated;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000003',true);
select public.sports_support_confirm_customer_booking('a4000000-0000-4000-8000-000000000003',true,'support confirmed player');

-- Hide the customer-facing sector while leaving booking operations enabled.
-- Existing customer cancellation and owner review must still work.
update public.platform_feature_controls set enabled=false where feature_key='sector_sports_visible';
set local role authenticated;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000002',true);
select public.sports_customer_cancel_booking('a4000000-0000-4000-8000-000000000002','feature disabled lifecycle test');
reset role;

set local role authenticated;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000001',true);
select public.sports_owner_update_booking('a4000000-0000-4000-8000-000000000003','rejected','feature disabled lifecycle test');

-- Switch back to the facility owner before asserting owner-only RLS behavior.
-- The previous RPC assertion intentionally ran as the platform admin.
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000001',true);

-- Owner reads remain available, but owner-managed inserts are blocked while off.
do $owner_rls$
declare v_count integer;
begin
  select count(*) into v_count from public.sports_facilities
  where id='a2000000-0000-4000-8000-000000000001';
  if v_count <> 1 then
    raise exception 'TEST_FAILURE: owner read was blocked while sector disabled';
  end if;
  begin
    insert into public.sports_facilities(owner_user_id,name,address,city)
    values ('a1000000-0000-4000-8000-000000000001','Blocked Owner Facility','456 Test Street','Cairo');
    raise exception 'TEST_FAILURE: owner facility insert unexpectedly succeeded while disabled';
  exception when insufficient_privilege then
    null;
  end;
end;
$owner_rls$;
reset role;

-- Catalog assertions ensure each command-specific restrictive policy exists
-- and the existing lifecycle/admin RPC grants were not revoked.
do $catalog$
declare v_definition text; v_policy_count integer; v_visibility_policy_count integer;
begin
  if not exists (
    select 1 from pg_trigger t join pg_class c on c.oid=t.tgrelid
    join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public' and c.relname='sports_bookings'
      and t.tgname='sports_booking_feature_gate' and not t.tgisinternal
  ) then raise exception 'TEST_FAILURE: booking insert feature trigger is missing'; end if;

  select pg_get_functiondef('public.sports_get_court_availability(uuid,date)'::regprocedure) into v_definition;
  if position('platform_feature_is_enabled' in v_definition)=0 or position('sports_bookings' in v_definition)=0
    or position('sector_sports_visible' in v_definition)=0 then
    raise exception 'TEST_FAILURE: availability RPC is missing one of the two server-side feature gates';
  end if;

  select count(*) into v_policy_count from pg_policies
  where schemaname='public'
    and tablename in ('sports_facilities','sports_courts','sports_court_hours','sports_court_pricing','sports_court_blackouts')
    and policyname like '%_feature_%';
  if v_policy_count <> 15 then
    raise exception 'TEST_FAILURE: expected 15 command-specific feature policies, got %',v_policy_count;
  end if;

  select count(*) into v_visibility_policy_count from pg_policies
  where schemaname='public'
    and policyname in ('sports_facilities_public_read','sports_courts_public_read','sports_hours_public_read','sports_pricing_public_read')
    and coalesce(qual,'') like '%sector_sports_visible%';
  if v_visibility_policy_count <> 4 then
    raise exception 'TEST_FAILURE: all four public discovery policies must require sector visibility, got %',v_visibility_policy_count;
  end if;

  if not has_function_privilege('authenticated','public.sports_list_my_bookings()','EXECUTE')
    or not has_function_privilege('authenticated','public.sports_customer_cancel_booking(uuid,text)','EXECUTE')
    or not has_function_privilege('authenticated','public.sports_owner_update_booking(uuid,text,text)','EXECUTE')
    or not has_function_privilege('authenticated','public.sports_admin_set_facility_approval(uuid,boolean)','EXECUTE') then
    raise exception 'TEST_FAILURE: existing booking lifecycle/admin RPC grants must remain available';
  end if;
end;
$catalog$;
rollback;
