-- Verify sports booking notification recipients, queue rows, and deduplication.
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

-- The owner cannot self-approve; approve through the platform-admin RPC.
reset role;
select set_config('request.jwt.claim.sub','b1000000-0000-4000-8000-000000000003',true);
select public.sports_admin_set_facility_approval(:'facility_id',true);

insert into public.sports_courts(facility_id,name,sport_type)
values (:'facility_id','Notification Test Court','football')
returning id as court_id \gset

-- Simulate the authenticated booking actor while the privileged test session
-- inserts the booking row; the trigger must notify only the facility owner.
select set_config('request.jwt.claim.sub','b1000000-0000-4000-8000-000000000002',true);
insert into public.sports_bookings(court_id,customer_user_id,starts_at,ends_at,amount,status)
values (:'court_id','b1000000-0000-4000-8000-000000000002',
        now()+interval '3 days',now()+interval '3 days 1 hour',100,'requested')
returning id as booking_id \gset
select set_config('test.booking_id', :'booking_id', true);

do $created_notification$
declare v_notifications integer; v_jobs integer;
begin
 select count(*) into v_notifications from public.maaref_notifications
 where user_id='b1000000-0000-4000-8000-000000000001'
   and event_key='sports-booking-created:'||current_setting('test.booking_id');
 if v_notifications <> 1 then
   raise exception 'TEST_FAILURE: booking request must create exactly one owner notification';
 end if;
 select count(*) into v_jobs from public.maaref_notification_jobs j
 join public.maaref_notifications n on n.id=j.notification_id
 where n.user_id='b1000000-0000-4000-8000-000000000001'
   and n.event_key='sports-booking-created:'||current_setting('test.booking_id');
 if v_jobs <> 2 then
   raise exception 'TEST_FAILURE: expected push and WhatsApp queue rows, got %',v_jobs;
 end if;
 if exists(select 1 from public.maaref_notifications
   where user_id='b1000000-0000-4000-8000-000000000002'
     and event_key='sports-booking-created:'||current_setting('test.booking_id')) then
   raise exception 'TEST_FAILURE: initial request notification must target the owner, not the customer';
 end if;
end;
$created_notification$;

-- A status transition performed by the facility owner must notify the customer,
-- not send a duplicate status notification back to the acting owner.
select set_config('request.jwt.claim.sub','b1000000-0000-4000-8000-000000000001',true);
update public.sports_bookings set status='confirmed'
where id=current_setting('test.booking_id')::uuid;

do $status_notification$
declare v_customer_count integer; v_owner_count integer; v_job_count integer;
begin
 select count(*) into v_customer_count from public.maaref_notifications
 where user_id='b1000000-0000-4000-8000-000000000002'
   and event_key='sports-booking-status:'||current_setting('test.booking_id')||':confirmed';
 select count(*) into v_owner_count from public.maaref_notifications
 where user_id='b1000000-0000-4000-8000-000000000001'
   and event_key='sports-booking-status-owner:'||current_setting('test.booking_id')||':confirmed';
 if v_customer_count <> 1 or v_owner_count <> 0 then
   raise exception 'TEST_FAILURE: owner status action must notify customer only (customer %, owner %)',v_customer_count,v_owner_count;
 end if;
 select count(*) into v_job_count from public.maaref_notification_jobs j
 join public.maaref_notifications n on n.id=j.notification_id
 where n.user_id='b1000000-0000-4000-8000-000000000002'
   and n.event_key='sports-booking-status:'||current_setting('test.booking_id')||':confirmed';
 if v_job_count <> 2 then
   raise exception 'TEST_FAILURE: expected two customer delivery queue rows, got %',v_job_count;
 end if;
end;
$status_notification$;

-- Replaying the same event key must not create duplicate notification or jobs.
select private.queue_maaref_notification(
 'b1000000-0000-4000-8000-000000000001',
 'sports-booking-created:'||current_setting('test.booking_id'),
 'system','duplicate attempt','duplicate attempt','sports-owner.html','{}'::jsonb
);
do $dedup$
declare v_notifications integer; v_jobs integer;
begin
 select count(*) into v_notifications from public.maaref_notifications
 where user_id='b1000000-0000-4000-8000-000000000001'
   and event_key='sports-booking-created:'||current_setting('test.booking_id');
 select count(*) into v_jobs from public.maaref_notification_jobs j
 join public.maaref_notifications n on n.id=j.notification_id
 where n.user_id='b1000000-0000-4000-8000-000000000001'
   and n.event_key='sports-booking-created:'||current_setting('test.booking_id');
 if v_notifications <> 1 or v_jobs <> 2 then
   raise exception 'TEST_FAILURE: notification deduplication failed (notifications %, jobs %)',v_notifications,v_jobs;
 end if;
end;
$dedup$;

rollback;
