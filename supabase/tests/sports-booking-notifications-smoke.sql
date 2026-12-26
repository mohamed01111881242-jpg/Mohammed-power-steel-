\set ON_ERROR_STOP on

-- The workflow provides a test double for Maaref's existing notification queue.
insert into auth.users(id) values
 ('10000000-0000-4000-8000-000000000001'),
 ('10000000-0000-4000-8000-000000000002'),
 ('10000000-0000-4000-8000-000000000003')
on conflict (id) do nothing;
insert into public.platform_admins(user_id)
 values ('10000000-0000-4000-8000-000000000001')
on conflict (user_id) do nothing;

select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
insert into public.sports_facilities(id,owner_user_id,name,address,city,is_approved)
values ('10000000-0000-4000-8000-000000000010','10000000-0000-4000-8000-000000000002',
 'Notification Test Facility','123 Test Street','Cairo',true);
insert into public.sports_courts(id,facility_id,name,sport_type,surface_type)
values ('10000000-0000-4000-8000-000000000011','10000000-0000-4000-8000-000000000010',
 'Notification Test Court','football','artificial grass');

select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',false);
insert into public.sports_bookings(id,court_id,customer_user_id,starts_at,ends_at,amount,status)
values ('10000000-0000-4000-8000-000000000020','10000000-0000-4000-8000-000000000011',
 '10000000-0000-4000-8000-000000000003','2030-01-07 14:00:00+02','2030-01-07 15:00:00+02',100,'requested');

do $$
begin
 if not exists (
  select 1 from private.test_maaref_notification_queue
  where user_id='10000000-0000-4000-8000-000000000002'
   and event_key='sports-booking-created:10000000-0000-4000-8000-000000000020'
   and target_path='sports-owner.html'
 ) then
  raise exception 'New sports booking did not notify the facility owner';
 end if;
end $$;

-- Owner confirms: notify customer, not the acting owner.
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
update public.sports_bookings set status='confirmed',owner_note='confirmed'
where id='10000000-0000-4000-8000-000000000020';

do $$
begin
 if not exists (
  select 1 from private.test_maaref_notification_queue
  where user_id='10000000-0000-4000-8000-000000000003'
   and event_key='sports-booking-status:10000000-0000-4000-8000-000000000020:confirmed'
   and target_path='sports.html'
 ) then
  raise exception 'Owner confirmation did not notify the customer';
 end if;
 if exists (
  select 1 from private.test_maaref_notification_queue
  where user_id='10000000-0000-4000-8000-000000000002'
   and event_key='sports-booking-status-owner:10000000-0000-4000-8000-000000000020:confirmed'
 ) then
  raise exception 'Owner received a redundant notification for their own action';
 end if;
end $$;

-- Customer cancels: notify owner, not the acting customer.
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',false);
update public.sports_bookings set status='cancelled',customer_note='cancelled by customer'
where id='10000000-0000-4000-8000-000000000020';

do $$
begin
 if not exists (
  select 1 from private.test_maaref_notification_queue
  where user_id='10000000-0000-4000-8000-000000000002'
   and event_key='sports-booking-status-owner:10000000-0000-4000-8000-000000000020:cancelled'
   and target_path='sports-owner.html'
 ) then
  raise exception 'Customer cancellation did not notify the facility owner';
 end if;
 if exists (
  select 1 from private.test_maaref_notification_queue
  where user_id='10000000-0000-4000-8000-000000000003'
   and event_key='sports-booking-status:10000000-0000-4000-8000-000000000020:cancelled'
 ) then
  raise exception 'Customer received a redundant notification for their own action';
 end if;
end $$;

select 'PASS: sports booking creation, owner confirmation, and customer cancellation queue notifications for the correct counterpart.' as result;
