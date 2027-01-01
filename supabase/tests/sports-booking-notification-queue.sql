-- Verify support-first booking notification recipients, queue rows, and deduplication.
-- Runs only against the disposable PostgreSQL database created by the CI workflow.
\set ON_ERROR_STOP on
begin;

insert into auth.users(id) values
 ('b1000000-0000-4000-8000-000000000001'),
 ('b1000000-0000-4000-8000-000000000002'),
 ('b1000000-0000-4000-8000-000000000003');
insert into public.platform_admins(user_id)
 values ('b1000000-0000-4000-8000-000000000003');

update public.platform_feature_controls
set enabled=true where feature_key='sports_bookings';

select set_config('request.jwt.claim.sub','b1000000-0000-4000-8000-000000000001',true);
insert into public.sports_facilities(owner_user_id,name,address,city)
values ('b1000000-0000-4000-8000-000000000001','Notification Test Center','123 Test Street','Cairo')
returning id as facility_id \gset

reset role;
select set_config('request.jwt.claim.sub','b1000000-0000-4000-8000-000000000003',true);
select public.sports_admin_set_facility_approval(:'facility_id',true);

insert into public.sports_courts(facility_id,name,sport_type)
values (:'facility_id','Notification Test Court','football')
returning id as court_id \gset

-- A fresh customer request must notify platform support, never the venue.
select set_config('request.jwt.claim.sub','b1000000-0000-4000-8000-000000000002',true);
insert into public.sports_bookings(
 court_id,customer_user_id,starts_at,ends_at,amount,customer_name,customer_phone,status
)
values (
 :'court_id','b1000000-0000-4000-8000-000000000002',
 now()+interval '3 days',now()+interval '3 days 1 hour',100,
 'Notification Test Player','01012345678','support_review'
)
returning id as booking_id \gset
select set_config('test.booking_id', :'booking_id', true);

do $created_notification$
declare v_admin_count integer; v_owner_count integer; v_jobs integer;
begin
 select count(*) into v_admin_count from public.maaref_notifications
 where user_id='b1000000-0000-4000-8000-000000000003'
   and event_key='sports-booking-support:'||current_setting('test.booking_id')||':b1000000-0000-4000-8000-000000000003';
 select count(*) into v_owner_count from public.maaref_notifications
 where user_id='b1000000-0000-4000-8000-000000000001'
   and event_key='sports-booking-created:'||current_setting('test.booking_id');
 if v_admin_count <> 1 or v_owner_count <> 0 then
   raise exception 'TEST_FAILURE: new booking must alert support only (support %, venue %)',v_admin_count,v_owner_count;
 end if;
 select count(*) into v_jobs from public.maaref_notification_jobs j
 join public.maaref_notifications n on n.id=j.notification_id
 where n.user_id='b1000000-0000-4000-8000-000000000003'
   and n.event_key='sports-booking-support:'||current_setting('test.booking_id')||':b1000000-0000-4000-8000-000000000003';
 if v_jobs <> 2 then
   raise exception 'TEST_FAILURE: expected push and WhatsApp support queue rows, got %',v_jobs;
 end if;
end;
$created_notification$;

-- Support confirms the player; both the customer and venue receive the hand-off.
select set_config('request.jwt.claim.sub','b1000000-0000-4000-8000-000000000003',true);
select public.sports_support_confirm_customer_booking(
 current_setting('test.booking_id')::uuid,true,'Player contacted and details confirmed'
);

do $support_forward$
declare v_customer_count integer; v_owner_count integer; v_status text;
begin
 select status into v_status from public.sports_bookings where id=current_setting('test.booking_id')::uuid;
 select count(*) into v_customer_count from public.maaref_notifications
 where user_id='b1000000-0000-4000-8000-000000000002'
   and event_key='sports-booking-status:'||current_setting('test.booking_id')||':owner_confirmation_pending';
 select count(*) into v_owner_count from public.maaref_notifications
 where user_id='b1000000-0000-4000-8000-000000000001'
   and event_key='sports-booking-status-owner:'||current_setting('test.booking_id')||':owner_confirmation_pending';
 if v_status<>'owner_confirmation_pending' or v_customer_count<>1 or v_owner_count<>1 then
   raise exception 'TEST_FAILURE: support hand-off must notify customer and venue (status %, customer %, venue %)',v_status,v_customer_count,v_owner_count;
 end if;
end;
$support_forward$;

-- The venue confirms availability; the customer is notified, not the acting venue.
select set_config('request.jwt.claim.sub','b1000000-0000-4000-8000-000000000001',true);
select public.sports_owner_update_booking(current_setting('test.booking_id')::uuid,'confirmed','Venue confirmed availability');

do $venue_confirmation$
declare v_customer_count integer; v_owner_count integer; v_jobs integer;
begin
 select count(*) into v_customer_count from public.maaref_notifications
 where user_id='b1000000-0000-4000-8000-000000000002'
   and event_key='sports-booking-status:'||current_setting('test.booking_id')||':confirmed';
 select count(*) into v_owner_count from public.maaref_notifications
 where user_id='b1000000-0000-4000-8000-000000000001'
   and event_key='sports-booking-status-owner:'||current_setting('test.booking_id')||':confirmed';
 if v_customer_count <> 1 or v_owner_count <> 0 then
   raise exception 'TEST_FAILURE: venue action must notify customer only (customer %, venue %)',v_customer_count,v_owner_count;
 end if;
 select count(*) into v_jobs from public.maaref_notification_jobs j
 join public.maaref_notifications n on n.id=j.notification_id
 where n.user_id='b1000000-0000-4000-8000-000000000002'
   and n.event_key='sports-booking-status:'||current_setting('test.booking_id')||':confirmed';
 if v_jobs <> 2 then
   raise exception 'TEST_FAILURE: expected two customer delivery queue rows, got %',v_jobs;
 end if;
end;
$venue_confirmation$;

-- Replaying the support event key must not create duplicate notification or jobs.
select private.queue_maaref_notification(
 'b1000000-0000-4000-8000-000000000003',
 'sports-booking-support:'||current_setting('test.booking_id')||':b1000000-0000-4000-8000-000000000003',
 'system','duplicate attempt','duplicate attempt','sports-owner.html','{}'::jsonb
);
do $dedup$
declare v_notifications integer; v_jobs integer;
begin
 select count(*) into v_notifications from public.maaref_notifications
 where user_id='b1000000-0000-4000-8000-000000000003'
   and event_key='sports-booking-support:'||current_setting('test.booking_id')||':b1000000-0000-4000-8000-000000000003';
 select count(*) into v_jobs from public.maaref_notification_jobs j
 join public.maaref_notifications n on n.id=j.notification_id
 where n.user_id='b1000000-0000-4000-8000-000000000003'
   and n.event_key='sports-booking-support:'||current_setting('test.booking_id')||':b1000000-0000-4000-8000-000000000003';
 if v_notifications <> 1 or v_jobs <> 2 then
   raise exception 'TEST_FAILURE: support notification deduplication failed (notifications %, jobs %)',v_notifications,v_jobs;
 end if;
end;
$dedup$;

rollback;
