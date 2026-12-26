\set ON_ERROR_STOP on

-- Applied after the recurring commute foundation, schedule, allocation-response,
-- group-request, and recovery migrations on an isolated PostgreSQL service.
insert into auth.users(id) values
 ('10000000-0000-4000-8000-000000000001'),
 ('10000000-0000-4000-8000-000000000002'),
 ('10000000-0000-4000-8000-000000000003')
on conflict (id) do nothing;

insert into public.bus_driver_profiles(user_id,approval_status,is_active,vehicle_seats,service_area,full_name,phone,vehicle_type,plate_number)
values ('10000000-0000-4000-8000-000000000001','approved',true,4,'Cairo','Smoke Driver','01000000000','Microbus','TEST-123')
on conflict (user_id) do update
set approval_status='approved',is_active=true,vehicle_seats=4,service_area='Cairo',full_name='Smoke Driver',phone='01000000000',vehicle_type='Microbus',plate_number='TEST-123';

insert into public.bus_routes(id,is_active,direction,paired_route_id,service_area,route_label)
values
 ('20000000-0000-4000-8000-000000000001',true,'outbound','20000000-0000-4000-8000-000000000002','Cairo','Smoke outbound'),
 ('20000000-0000-4000-8000-000000000002',true,'return','20000000-0000-4000-8000-000000000001','Cairo','Smoke return')
on conflict (id) do nothing;

insert into public.bus_commute_lines(
 id,owner_user_id,driver_id,line_name,outbound_route_id,return_route_id,
 weekdays,starts_on,ends_on,status
) values (
 '30000000-0000-4000-8000-000000000001',
 '10000000-0000-4000-8000-000000000001',
 '10000000-0000-4000-8000-000000000001',
 'Smoke Test Line',
 '20000000-0000-4000-8000-000000000001',
 '20000000-0000-4000-8000-000000000002',
 array[1]::smallint[],'2030-01-07','2030-01-07','pending'
);

insert into public.bus_commute_direction_schedules(
 id,commute_line_id,direction,route_id,departure_time
) values (
 '40000000-0000-4000-8000-000000000001',
 '30000000-0000-4000-8000-000000000001',
 'outbound','20000000-0000-4000-8000-000000000001','08:00'
);

insert into public.bus_commute_direction_schedules(
 id,commute_line_id,direction,route_id,departure_time
) values (
 '40000000-0000-4000-8000-000000000002',
 '30000000-0000-4000-8000-000000000001',
 'return','20000000-0000-4000-8000-000000000002','17:00'
);

-- Admin review RPCs must list the pending line and activate it only after
-- checking the approved driver, paired active routes, and both schedules.
select public.bus_commute_admin_set_line_status(
 '30000000-0000-4000-8000-000000000001','active'
);
do $admin_commute$
declare v_line_count integer;
begin
 select count(*)::integer into v_line_count
 from public.bus_commute_admin_list_lines()
 where id='30000000-0000-4000-8000-000000000001'
   and status='active'
   and driver_name='Smoke Driver'
   and outbound_route='Smoke outbound'
   and return_route='Smoke return'
   and jsonb_array_length(schedules)=2;
 if v_line_count <> 1 then
   raise exception 'Admin commute line list/approval did not return the activated line and both schedules';
 end if;
end $admin_commute$;

insert into public.bus_commute_occurrences(
 id,direction_schedule_id,commute_line_id,service_date,driver_id,route_id,departure_at,status
) values (
 '50000000-0000-4000-8000-000000000001',
 '40000000-0000-4000-8000-000000000001',
 '30000000-0000-4000-8000-000000000001',
 '2030-01-07',
 '10000000-0000-4000-8000-000000000001',
 '20000000-0000-4000-8000-000000000001',
 '2030-01-07 08:00:00+02','scheduled'
);

set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
select public.bus_commute_submit_group_request(
 'Smoke Test Group','Smoke Test Org',
 '20000000-0000-4000-8000-000000000001','outbound',
 null,null,'2030-01-07','2030-01-14',array[1]::smallint[],
 '[{"display_name":"Passenger One"},{"display_name":"Passenger Two"},{"display_name":"Passenger Three"}]'::jsonb
) as request_id \gset
select set_config('test.request_id', :'request_id', false);

select id as passenger_one
from public.bus_commute_passengers
where commute_request_id=:'request_id'::uuid and display_name='Passenger One' \gset
select set_config('test.passenger_one', :'passenger_one', false);
select id as passenger_two
from public.bus_commute_passengers
where commute_request_id=:'request_id'::uuid and display_name='Passenger Two' \gset
select id as passenger_three
from public.bus_commute_passengers
where commute_request_id=:'request_id'::uuid and display_name='Passenger Three' \gset
select set_config('test.passenger_three', :'passenger_three', false);

-- Reject an offer: request and occurrence must become available again.
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
select public.bus_commute_driver_offer_passengers(
 :'request_id'::uuid,'50000000-0000-4000-8000-000000000001',
 array[:'passenger_one'::uuid]
) as rejected_offer_id \gset
select set_config('test.rejected_offer_id', :'rejected_offer_id', false);
select public.bus_commute_driver_respond_allocation(:'rejected_offer_id'::uuid,false);
reset role;
do $$
begin
 if (select status from public.bus_commute_requests where id=current_setting('test.request_id')::uuid) <> 'submitted' then
  raise exception 'Rejected offer did not restore request to submitted';
 end if;
 if (select status from public.bus_commute_occurrences where id='50000000-0000-4000-8000-000000000001') <> 'scheduled' then
  raise exception 'Rejected offer did not restore occurrence to scheduled';
 end if;
end $$;
set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);

-- Expire another offer and verify that the same passenger can be offered again.
select public.bus_commute_driver_offer_passengers(
 :'request_id'::uuid,'50000000-0000-4000-8000-000000000001',
 array[:'passenger_one'::uuid]
) as expired_offer_id \gset
select set_config('test.expired_offer_id', :'expired_offer_id', false);
reset role;
update public.bus_commute_allocations
set expires_at=now()-interval '1 minute'
where id=:'expired_offer_id'::uuid;
set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
select public.bus_commute_driver_respond_allocation(:'expired_offer_id'::uuid,true);
reset role;
do $$
begin
 if (select status from public.bus_commute_allocations where id=current_setting('test.expired_offer_id')::uuid) <> 'expired' then
  raise exception 'Expired offer was not marked expired';
 end if;
 if (select status from public.bus_commute_requests where id=current_setting('test.request_id')::uuid) <> 'submitted' then
  raise exception 'Expired offer did not restore request to submitted';
 end if;
 if (select status from public.bus_commute_occurrences where id='50000000-0000-4000-8000-000000000001') <> 'scheduled' then
  raise exception 'Expired offer did not restore occurrence to scheduled';
 end if;
end $$;
set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);

-- The open-request RPC returns only the two unallocated passengers, not the passenger
-- who has a current offer; it exposes names/IDs for roster handling only.
select public.bus_commute_driver_offer_passengers(
 :'request_id'::uuid,'50000000-0000-4000-8000-000000000001',
 array[:'passenger_one'::uuid]
) as active_offer_id \gset
select set_config('test.active_offer_id', :'active_offer_id', false);
do $$
declare v_payload jsonb;
begin
 select passengers into v_payload
 from public.bus_commute_driver_list_open_requests('50000000-0000-4000-8000-000000000001');
 if jsonb_array_length(v_payload) <> 2 then
  raise exception 'Driver open-request RPC did not return exactly two unallocated passengers';
 end if;
 if v_payload @> jsonb_build_array(jsonb_build_object('id',current_setting('test.passenger_one')::uuid)) then
  raise exception 'Driver open-request RPC exposed a passenger with an active offer';
 end if;
 if v_payload::text like '%passenger_user_id%' then
  raise exception 'Driver open-request RPC exposed passenger account identity';
 end if;
end $$;

-- A driver accepts a current offer; the request becomes partially allocated.
select public.bus_commute_driver_respond_allocation(:'active_offer_id'::uuid,true);
reset role;
do $$
begin
 if (select status from public.bus_commute_allocations where id=current_setting('test.active_offer_id')::uuid) <> 'accepted' then
  raise exception 'Driver acceptance was not persisted';
 end if;
 if (select status from public.bus_commute_requests where id=current_setting('test.request_id')::uuid) <> 'partially_allocated' then
  raise exception 'Partially assigned group request has the wrong status';
 end if;
 if (select status from public.bus_commute_occurrences where id='50000000-0000-4000-8000-000000000001') <> 'confirmed' then
  raise exception 'Accepted occurrence was not confirmed';
 end if;
end $$;

reset role;
\echo 'PASS: recurring commute migrations applied; rejected/expired offers release passengers; re-offers work; open-request RPC hides active allocations and account identifiers; acceptance updates request/occurrence state.'

-- The organization sees every passenger, the latest offer/decision, driver and
-- vehicle details, and seat counts, but never receives passenger/driver auth IDs.
set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
do $requester_tracking$
declare
  v_total integer;
  v_accepted integer;
  v_driver text;
  v_plate text;
  v_remaining integer;
  v_result text;
begin
  select count(*)::integer into v_total
  from public.bus_commute_requester_list_status()
  where request_id=current_setting('test.request_id')::uuid;
  if v_total<>6 then
    raise exception 'Daily requester tracking did not return three passengers for each of two service dates';
  end if;
  if (select count(*) from public.bus_commute_requester_list_status()
      where request_id=current_setting('test.request_id')::uuid
        and service_date='2030-01-14' and allocation_id is null)<>3 then
    raise exception 'Daily requester tracking did not show all passengers as unassigned on the second service date';
  end if;
  select count(*)::integer, max(driver_name), max(plate_number), max(remaining_seats)
  into v_accepted,v_driver,v_plate,v_remaining
  from public.bus_commute_requester_list_status()
  where request_id=current_setting('test.request_id')::uuid
    and allocation_status='accepted';
  if v_accepted<>1 or v_driver<>'Smoke Driver' or v_plate<>'TEST-123' or v_remaining<>3 then
    raise exception 'Requester tracking did not expose the accepted driver, vehicle and remaining capacity';
  end if;
  v_result:=pg_get_function_result('public.bus_commute_requester_list_status()'::regprocedure);
  if v_result ilike '%user_id%' then
    raise exception 'Requester tracking exposed an account identifier in its return contract';
  end if;
end
$requester_tracking$;
reset role;

\echo 'PASS: requester tracking returns the full passenger roster, latest allocation, driver/vehicle details and remaining seats without auth identifiers.'


-- A second approved driver has a different occurrence on the same service date.
-- The accepted passenger must not appear in that driver's open roster or be offerable.
insert into public.bus_driver_profiles(
 user_id,approval_status,is_active,vehicle_seats,service_area,full_name,phone,vehicle_type,plate_number
) values (
 '10000000-0000-4000-8000-000000000003','approved',true,4,'Cairo',
 'Smoke Driver Two','01000000001','Van','TEST-456'
);
insert into public.bus_commute_lines(
 id,owner_user_id,driver_id,line_name,outbound_route_id,return_route_id,
 weekdays,starts_on,ends_on,status
) values (
 '30000000-0000-4000-8000-000000000002',
 '10000000-0000-4000-8000-000000000003',
 '10000000-0000-4000-8000-000000000003',
 'Smoke Test Line Two',
 '20000000-0000-4000-8000-000000000001',
 '20000000-0000-4000-8000-000000000002',
 array[1]::smallint[],'2030-01-07','2030-01-07','active'
);
insert into public.bus_commute_direction_schedules(
 id,commute_line_id,direction,route_id,departure_time
) values (
 '40000000-0000-4000-8000-000000000003',
 '30000000-0000-4000-8000-000000000002',
 'outbound','20000000-0000-4000-8000-000000000001','08:30'
);
insert into public.bus_commute_occurrences(
 id,direction_schedule_id,commute_line_id,service_date,driver_id,route_id,departure_at,status
) values (
 '50000000-0000-4000-8000-000000000002',
 '40000000-0000-4000-8000-000000000003',
 '30000000-0000-4000-8000-000000000002',
 '2030-01-07',
 '10000000-0000-4000-8000-000000000003',
 '20000000-0000-4000-8000-000000000001',
 '2030-01-07 08:30:00+02','scheduled'
);

set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',false);
do $same_date_visibility$
declare v_passengers jsonb;
begin
 select passengers into v_passengers
 from public.bus_commute_driver_list_open_requests('50000000-0000-4000-8000-000000000002');
 if jsonb_array_length(v_passengers)<>2 then
   raise exception 'Same-date driver roster did not hide the passenger already accepted by another vehicle';
 end if;
 if v_passengers @> jsonb_build_array(jsonb_build_object('id',current_setting('test.passenger_one')::uuid)) then
   raise exception 'A passenger accepted by another vehicle on the same date appeared in the open roster';
 end if;
end
$same_date_visibility$;

do $same_date_duplicate_offer$
begin
  begin
    perform public.bus_commute_driver_offer_passengers(
      current_setting('test.request_id')::uuid,
      '50000000-0000-4000-8000-000000000002',
      array[current_setting('test.passenger_one')::uuid]
    );
    raise exception 'Duplicate same-date passenger offer unexpectedly succeeded';
  exception when raise_exception then
    if sqlerrm='Duplicate same-date passenger offer unexpectedly succeeded' then
      raise;
    end if;
    if sqlerrm not like '%تاريخ الخدمة نفسه%' then
      raise exception 'Unexpected same-date duplicate rejection: %',sqlerrm;
    end if;
  end;
end
$same_date_duplicate_offer$;

-- A different, still-unallocated passenger can be offered and accepted by driver two.
select public.bus_commute_driver_offer_passengers(
 current_setting('test.request_id')::uuid,
 '50000000-0000-4000-8000-000000000002',
 array[:'passenger_two'::uuid]
) as second_driver_offer_id \gset
select set_config('test.second_driver_offer_id', :'second_driver_offer_id', false);
select public.bus_commute_driver_respond_allocation(:'second_driver_offer_id'::uuid,true);
reset role;
do $same_date_success$
begin
 if (select status from public.bus_commute_allocations where id=current_setting('test.second_driver_offer_id')::uuid) <> 'accepted' then
   raise exception 'Second driver could not accept an unallocated passenger on the same service date';
 end if;
 if (select status from public.bus_commute_occurrences where id='50000000-0000-4000-8000-000000000002') <> 'confirmed' then
   raise exception 'Second driver occurrence was not confirmed after acceptance';
 end if;
end
$same_date_success$;

\echo 'PASS: same-date passenger allocation is unique across drivers/occurrences; duplicate passengers are hidden and rejected while other passengers remain offerable.'


-- Organization controls: rename/remove only unallocated passengers, preserve audit,
-- reject cancellation of a date with accepted seats, and cancel only the selected date.
set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
select public.bus_commute_requester_manage_passenger(:'passenger_three'::uuid,'rename','Passenger Three Updated');
select public.bus_commute_requester_manage_passenger(:'passenger_three'::uuid,'remove',null);
reset role;

do $requester_passenger_history$
begin
 if exists (select 1 from public.bus_commute_passengers
            where id=current_setting('test.passenger_three')::uuid and is_active) then
   raise exception 'Removed passenger remained active';
 end if;
 if (select count(*) from public.bus_commute_request_change_log
     where passenger_id=current_setting('test.passenger_three')::uuid
       and action in ('passenger_renamed','passenger_removed'))<>2 then
   raise exception 'Passenger rename/removal audit history was not preserved';
 end if;
end
$requester_passenger_history$;
set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);

do $requester_reopen_day$
declare v_count integer;
begin
 v_count:=public.bus_commute_requester_reopen_unallocated_day(
   current_setting('test.request_id')::uuid,'2030-01-14'
 );
 if v_count<>2 then raise exception 'Reopen did not return the two active unallocated passengers'; end if;
end
$requester_reopen_day$;
reset role;
do $requester_reopen_audit$
begin
 if (select count(*) from public.bus_commute_request_change_log
     where commute_request_id=current_setting('test.request_id')::uuid
       and action='distribution_reopened' and service_date='2030-01-14')<>1 then
   raise exception 'Reopening distribution was not audited';
 end if;
end
$requester_reopen_audit$;
set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);

do $accepted_day_cancel_guard$
begin
 begin
   perform public.bus_commute_requester_cancel_service_day(
     current_setting('test.request_id')::uuid,'2030-01-07','should be blocked'
   );
   raise exception 'Cancelling a day with accepted seats unexpectedly succeeded';
 exception when raise_exception then
   if sqlerrm='Cancelling a day with accepted seats unexpectedly succeeded' then raise; end if;
   if sqlerrm not like '%قبول%' then
     raise exception 'Unexpected accepted-day cancellation rejection: %',sqlerrm;
   end if;
 end;
end
$accepted_day_cancel_guard$;

select public.bus_commute_requester_cancel_service_day(
 current_setting('test.request_id')::uuid,'2030-01-14','organization smoke test'
);
reset role;

do $requester_day_cancel$
declare v_count integer; v_cancelled integer;
begin
 select count(*)::integer,count(*) filter (where service_day_cancelled)::integer
 into v_count,v_cancelled
 from public.bus_commute_requester_list_status()
 where request_id=current_setting('test.request_id')::uuid
   and service_date='2030-01-14';
 if v_count<>2 or v_cancelled<>2 then
   raise exception 'Single-day cancellation did not remain visible for the two active passengers';
 end if;
 if exists (select 1 from public.bus_commute_cancelled_service_days
            where commute_request_id=current_setting('test.request_id')::uuid
              and service_date='2030-01-07') then
   raise exception 'Cancelling one date changed another service date';
 end if;
 if (select count(*) from public.bus_commute_request_change_log
     where commute_request_id=current_setting('test.request_id')::uuid
       and action='service_day_cancelled' and service_date='2030-01-14')<>1 then
   raise exception 'Service-day cancellation audit event was not recorded exactly once';
 end if;
end
$requester_day_cancel$;
reset role;

\echo 'PASS: requester can rename/remove only unallocated passengers with audit history; accepted days cannot be cancelled; one service date can be cancelled without affecting other dates.'
