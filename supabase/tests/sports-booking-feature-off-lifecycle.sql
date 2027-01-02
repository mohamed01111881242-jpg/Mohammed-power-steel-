\set ON_ERROR_STOP on

-- The workflow bootstraps minimal auth.users/auth.uid/platform_admins before
-- applying the migration. Use fixed UUIDs so this test is deterministic.
insert into auth.users(id) values
 ('00000000-0000-4000-8000-000000000001'),
 ('00000000-0000-4000-8000-000000000002'),
 ('00000000-0000-4000-8000-000000000003'),
 ('00000000-0000-4000-8000-000000000004');
insert into public.platform_admins(user_id)
 values ('00000000-0000-4000-8000-000000000001');

begin;

-- This suite tests the operational switch independently; public sector visibility
-- must also be explicitly enabled for the initial availability assertions.
insert into public.platform_feature_controls(feature_key,enabled,message)
values ('sector_sports_visible',true,'Test fixture: sports sector visible')
on conflict (feature_key) do update set enabled=true, message=excluded.message;

-- Enable only inside this disposable test transaction so the normal booking flow can run.
update public.platform_feature_controls set enabled=true where feature_key='sports_bookings';

-- Owner creates an unapproved facility and its first court.
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',true);
insert into public.sports_facilities(owner_user_id,name,address,city)
values(auth.uid(),'Test Sports Center','123 Test Street','Cairo')
returning id as facility_id \gset
select set_config('test.facility_id', :'facility_id', true);
insert into public.sports_courts(facility_id,name,sport_type,surface_type)
values(:'facility_id','Court A','football','artificial grass')
returning id as court_id \gset
select set_config('test.court_id', :'court_id', true);
insert into public.sports_court_hours(court_id,weekday,opens_at,closes_at,is_closed)
values(:'court_id',1,'08:00','22:00',false);
insert into public.sports_court_hours(court_id,weekday,opens_at,closes_at,is_closed)
values(:'court_id',0,'00:00','00:00',true);
insert into public.sports_court_pricing(court_id,weekday,starts_at,ends_at,duration_minutes,price)
values(:'court_id',1,'08:00','22:00',60,100);

-- An owner cannot self-approve a new facility.
do $$
begin
 begin
  insert into public.sports_facilities(owner_user_id,name,address,city,is_approved)
  values(auth.uid(),'Should Not Publish','456 Test Street','Cairo',true);
  raise exception 'Self-approval unexpectedly succeeded';
 exception when insufficient_privilege then
  null;
 end;
end $$;

-- Only the platform admin can approve the facility.
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
select public.sports_admin_set_facility_approval(:'facility_id',true);
do $$
begin
 if not exists(select 1 from public.sports_admin_list_facilities()
   where id=current_setting('test.facility_id')::uuid and is_approved) then
  raise exception 'Admin review queue did not return the approved facility';
 end if;
end $$;

-- A second facility owner may manage only their own unpublished facility.
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000004',true);
insert into public.sports_facilities(owner_user_id,name,address,city)
values(auth.uid(),'Second Owner Center','789 Other Street','Cairo')
returning id as second_facility_id \gset
insert into public.sports_courts(facility_id,name,sport_type,surface_type)
values(:'second_facility_id','Second Owner Court','padel','acrylic')
returning id as second_court_id \gset
insert into public.sports_court_hours(court_id,weekday,opens_at,closes_at,is_closed)
values(:'second_court_id',1,'08:00','22:00',false);
insert into public.sports_court_pricing(court_id,weekday,starts_at,ends_at,duration_minutes,price)
values(:'second_court_id',1,'08:00','22:00',60,200);
do $owner_isolation$
declare v_rows integer;
begin
 update public.sports_facilities set name='Hijacked Center'
 where id=current_setting('test.facility_id')::uuid;
 get diagnostics v_rows = row_count;
 if v_rows <> 0 then raise exception 'Another owner modified a facility they do not own'; end if;
 update public.sports_courts set name='Hijacked Court'
 where id=current_setting('test.court_id')::uuid;
 get diagnostics v_rows = row_count;
 if v_rows <> 0 then raise exception 'Another owner modified a court they do not own'; end if;
 update public.sports_court_hours set closes_at='23:00'
 where court_id=current_setting('test.court_id')::uuid and weekday=1;
 get diagnostics v_rows = row_count;
 if v_rows <> 0 then raise exception 'Another owner modified hours they do not own'; end if;
 update public.sports_court_pricing set price=1
 where court_id=current_setting('test.court_id')::uuid and weekday=1;
 get diagnostics v_rows = row_count;
 if v_rows <> 0 then raise exception 'Another owner modified pricing they do not own'; end if;
end $owner_isolation$;

-- Customer one sees slots and creates a booking request.
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000003',true);
do $$
begin
 if not exists(select 1 from public.sports_get_court_availability(
   current_setting('test.court_id')::uuid,date '2030-01-07') where starts_at='2030-01-07 10:00:00+02'::timestamptz) then
  raise exception 'Expected 10:00 slot to be available';
 end if;
end $$;
do $$
begin
 begin
  perform public.sports_create_booking(
   current_setting('test.court_id')::uuid,'2030-01-07 10:15:00+02'::timestamptz,
   '2030-01-07 11:15:00+02'::timestamptz,'Test Customer','01000000001','off-grid attempt'
  );
  raise exception 'Off-grid booking unexpectedly succeeded';
 exception when others then
  if sqlerrm not like 'Booking must start on a 30-minute boundary%' then raise; end if;
 end;
end $$;
select public.sports_create_booking(
 current_setting('test.court_id')::uuid,'2030-01-07 10:00:00+02'::timestamptz,
 '2030-01-07 11:00:00+02'::timestamptz,'Test Customer One','01000000001','first customer'
) as booking_id \gset
select set_config('test.booking_id', :'booking_id', true);
do $$
begin
 begin
  perform public.sports_create_booking(
   current_setting('test.court_id')::uuid,'2030-01-07 10:00:00+02'::timestamptz,
   '2030-01-07 11:00:00+02'::timestamptz,'Test Customer Two','01000000002','overlap while support review'
  );
  raise exception 'Overlapping support-review booking unexpectedly succeeded';
 exception when sqlstate '23P01' then
  null;
 end;
end $$;
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
do $$
begin
 if not exists(
  select 1 from public.sports_support_list_booking_queue()
  where id=current_setting('test.booking_id')::uuid
    and customer_name='Test Customer One'
    and customer_phone='01000000001'
 ) then
  raise exception 'Support queue must expose the full player name and contact phone';
 end if;
end $$;
select public.sports_support_confirm_customer_booking(current_setting('test.booking_id')::uuid,true,'support confirmed player');
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000003',true);
do $$
begin
 if not exists(select 1 from public.sports_list_my_bookings()
   where id=current_setting('test.booking_id')::uuid and is_customer) then
  raise exception 'Customer booking list did not mark own booking';
 end if;
end $$;

-- Another customer cannot acquire the same interval; adjacent interval is valid.
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000004',true);
do $$
begin
 begin
  perform public.sports_create_booking(
   current_setting('test.court_id')::uuid,'2030-01-07 10:00:00+02'::timestamptz,
   '2030-01-07 11:00:00+02'::timestamptz,'Test Customer Two','01000000002','overlap attempt'
  );
  raise exception 'Overlapping booking unexpectedly succeeded';
 exception when sqlstate '23P01' then
  null;
 end;
end $$;
select public.sports_create_booking(
 current_setting('test.court_id')::uuid,'2030-01-07 11:00:00+02'::timestamptz,
 '2030-01-07 12:00:00+02'::timestamptz,'Test Customer Two','01000000002','adjacent booking'
) as adjacent_booking_id \gset
select set_config('test.adjacent_booking_id', :'adjacent_booking_id', true);
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
select public.sports_support_confirm_customer_booking(current_setting('test.adjacent_booking_id')::uuid,true,'support confirmed second player');

-- Verify on-arrival cash collection, rate snapshot, and commission settlement.
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000004',true);
select public.sports_create_booking(
 current_setting('test.court_id')::uuid,'2030-01-07 13:00:00+02'::timestamptz,
 '2030-01-07 14:00:00+02'::timestamptz,'Cash Test Player','01000000004','cash at arrival'
) as cash_booking_id \gset
select set_config('test.cash_booking_id', :'cash_booking_id', true);
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
select public.sports_support_confirm_customer_booking(current_setting('test.cash_booking_id')::uuid,true,'cash test player confirmed');
select public.sports_admin_set_facility_commission_rate(current_setting('test.facility_id')::uuid,10);
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',true);
select public.sports_owner_update_booking(current_setting('test.cash_booking_id')::uuid,'confirmed','venue accepted');
reset role;
update public.sports_bookings set starts_at=now()-interval '1 minute',ends_at=now()+interval '59 minutes'
where id=current_setting('test.cash_booking_id')::uuid;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',true);
select * from public.sports_owner_record_booking_collection(current_setting('test.cash_booking_id')::uuid,'cash received at arrival');
do $cash_duplicate$
begin
 begin
  perform public.sports_owner_record_booking_collection(current_setting('test.cash_booking_id')::uuid,'duplicate attempt');
  raise exception 'Duplicate cash collection unexpectedly succeeded';
 exception when sqlstate '23505' then null;
 end;
end $cash_duplicate$;
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
select public.sports_admin_record_commission_settlement(
 current_setting('test.facility_id')::uuid,10,'c1000000-0000-4000-8000-000000000001'::uuid,'cash-test','settlement test'
);
do $commission_balance$
begin
 if not exists(select 1 from public.sports_admin_list_commission_accounts()
   where facility_id=current_setting('test.facility_id')::uuid and commission_due=10 and commission_received=10 and outstanding=0) then
  raise exception 'Commission receivable and settlement ledger do not reconcile';
 end if;
end $commission_balance$;
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000004',true);

-- Customer two cannot read or cancel customer one's booking directly or through the scoped RPC.
do $$
begin
 if exists(select 1 from public.sports_list_my_bookings()
   where id=current_setting('test.booking_id')::uuid) then
  raise exception 'Cross-customer booking read unexpectedly succeeded';
 end if;
 begin
  perform count(*) from public.sports_bookings;
  raise exception 'Direct booking table read unexpectedly succeeded';
 exception when insufficient_privilege then
  null;
 end;
end $$;
do $$
begin
 begin
  perform public.sports_customer_cancel_booking(current_setting('test.booking_id')::uuid,'unauthorized');
  raise exception 'Cross-customer cancellation unexpectedly succeeded';
 exception when insufficient_privilege then
  null;
 end;
end $$;

-- A different facility owner cannot confirm or reject this booking.
do $other_owner_booking$
begin
 begin
  perform public.sports_owner_update_booking(current_setting('test.booking_id')::uuid,'confirmed','unauthorized owner');
  raise exception 'Another owner changed a booking outside their facility';
 exception when insufficient_privilege then
  null;
 end;
end $other_owner_booking$;

-- Owner can confirm the first booking; customer one can then cancel it.
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',true);
select public.sports_owner_update_booking(current_setting('test.booking_id')::uuid,'confirmed','approved by owner');
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
select public.sports_admin_set_booking_cancellation_hours(36);
-- Inspect the immutable booking snapshot as the database owner in this disposable test.
reset role;
do $$
begin
 if (select cancellation_free_hours_snapshot from public.sports_bookings where id=current_setting('test.booking_id')::uuid) <> 24 then
  raise exception 'Changing the policy must not alter an already confirmed booking snapshot';
 end if;
end $$;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
select public.sports_admin_set_booking_cancellation_hours(24);
reset role;
insert into public.sports_bookings(
 court_id,customer_user_id,starts_at,ends_at,amount,customer_name,customer_phone,status,cancellation_free_hours_snapshot
)
values(
 current_setting('test.court_id')::uuid,'00000000-0000-4000-8000-000000000003',
 now()+interval '23 hours',now()+interval '24 hours',100,'Late Test Player','01000000003','confirmed',24
) returning id as late_booking_id \gset
select set_config('test.late_booking_id', :'late_booking_id', true);
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000003',true);
select public.sports_customer_cancel_booking(current_setting('test.late_booking_id')::uuid,'late cancellation test');
reset role;
do $$
begin
 if not (select cancellation_is_late from public.sports_bookings where id=current_setting('test.late_booking_id')::uuid) then
  raise exception 'Cancellation inside the free-cancellation window must be marked late';
 end if;
end $$;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',true);
do $$
begin
 if not exists(select 1 from public.sports_list_my_bookings()
   where id=current_setting('test.booking_id')::uuid and not is_customer) then
  raise exception 'Facility owner could not list their own booking without receiving customer identity';
 end if;
end $$;

-- Owner changes the published price after booking; the existing booking amount must remain unchanged.
update public.sports_court_pricing set price=150 where court_id=current_setting('test.court_id')::uuid and weekday=1;

-- Owner adds a blackout; availability must omit the blocked slot.
insert into public.sports_court_blackouts(court_id,starts_at,ends_at,reason)
values(:'court_id','2030-01-07 12:00:00+02'::timestamptz,
 '2030-01-07 13:00:00+02'::timestamptz,'maintenance');

reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000003',true);
do $$
begin
 if exists(select 1 from public.sports_get_court_availability(
   current_setting('test.court_id')::uuid,date '2030-01-07')
   where starts_at='2030-01-07 12:00:00+02'::timestamptz) then
  raise exception 'Blackout slot was incorrectly exposed';
 end if;
 begin
  perform public.sports_create_booking(
   current_setting('test.court_id')::uuid,'2030-01-07 12:00:00+02'::timestamptz,
   '2030-01-07 13:00:00+02'::timestamptz,'Test Customer Two','01000000002','blackout attempt'
  );
  raise exception 'Booking during blackout unexpectedly succeeded';
 exception when others then
  if sqlerrm not like 'Court is blocked%' then raise; end if;
 end;
end $$;
select public.sports_customer_cancel_booking(current_setting('test.booking_id')::uuid,'cancelled by customer');

reset role;
do $$
begin
 if (select count(*) from public.sports_booking_events where booking_id=current_setting('test.booking_id')::uuid) <> 4 then
  raise exception 'Expected create, support-forward, owner-confirm, and cancel audit events';
 end if;
 if (select amount from public.sports_bookings where id=current_setting('test.booking_id')::uuid) <> 100 then
  raise exception 'Booking amount snapshot changed unexpectedly';
 end if;
 if (select status from public.sports_bookings where id=current_setting('test.booking_id')::uuid) <> 'cancelled' then
  raise exception 'Customer cancellation did not persist';
 end if;
 if (select cancellation_is_late from public.sports_bookings where id=current_setting('test.booking_id')::uuid) then
  raise exception 'Cancellation more than 24 hours before start must remain free and not be marked late';
 end if;
end $$;

-- Disable the sector while a second, already-created booking remains active.
reset role;
update public.platform_feature_controls set enabled=false where feature_key='sports_bookings';

-- New availability must disappear, but existing booking history remains readable.
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',true);
do $off_availability$
begin
 if exists(select 1 from public.sports_get_court_availability(
   current_setting('test.court_id')::uuid,date '2030-01-07')) then
  raise exception 'Feature-off state still exposes bookable availability';
 end if;
 if not exists(select 1 from public.sports_list_my_bookings()
   where id=current_setting('test.adjacent_booking_id')::uuid) then
  raise exception 'Owner cannot read an existing booking while sector is disabled';
 end if;
end $off_availability$;

-- Owners cannot alter facility configuration while disabled, but can still
-- process an existing booking through the dedicated lifecycle RPC.
do $off_owner$
declare v_rows integer;
begin
 update public.sports_court_pricing set price=999
 where court_id=current_setting('test.court_id')::uuid and weekday=1;
 get diagnostics v_rows = row_count;
 if v_rows <> 0 then raise exception 'Owner changed pricing while sports sector was disabled'; end if;
end $off_owner$;
select public.sports_owner_update_booking(
 current_setting('test.adjacent_booking_id')::uuid,'confirmed','processed while sector disabled');

-- A new booking attempt must fail closed at the table trigger, while a customer
-- can still cancel an existing booking and settle the commitment safely.
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000004',true);
do $off_create$
begin
 begin
  perform public.sports_create_booking(
   current_setting('test.court_id')::uuid,'2030-01-07 13:00:00+02'::timestamptz,
   '2030-01-07 14:00:00+02'::timestamptz,'Test Customer Two','01000000002','must be rejected while disabled');
  raise exception 'New booking unexpectedly succeeded while sports was disabled';
 exception when sqlstate '55000' then
  null;
 end;
end $off_create$;
select public.sports_customer_cancel_booking(
 current_setting('test.adjacent_booking_id')::uuid,'cancelled while sector disabled');

reset role;
do $off_final$
begin
 if (select status from public.sports_bookings where id=current_setting('test.adjacent_booking_id')::uuid) <> 'cancelled' then
  raise exception 'Existing booking could not be cancelled while sports was disabled';
 end if;
 if public.platform_feature_is_enabled('sports_bookings') then
  raise exception 'Sports feature was unexpectedly enabled after off-state checks';
 end if;
end $off_final$;

rollback;
