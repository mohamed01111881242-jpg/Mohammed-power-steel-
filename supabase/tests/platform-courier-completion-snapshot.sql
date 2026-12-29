-- Disposable PostgreSQL only. Apply the proposal SQL in a local/isolated database first.
-- This fixture verifies quote snapshotting, completion idempotency, missing/expired quote handling,
-- immutable facts, and that this non-financial proposal does not credit the courier wallet.
\set ON_ERROR_STOP on
begin;

insert into auth.users(id) values
 ('b1000000-0000-4000-8000-000000000011'),
 ('b1000000-0000-4000-8000-000000000012')
on conflict(id) do nothing;

insert into public.organizations(id,name,account_type,created_by,is_listed,city)
values ('b2000000-0000-4000-8000-000000000011','Platform Courier Snapshot Test','restaurant',
 'b1000000-0000-4000-8000-000000000012',false,'القاهرة')
on conflict(id) do nothing;

insert into public.platform_courier_profiles(user_id,display_name,approval_status)
values ('b1000000-0000-4000-8000-000000000011','Snapshot Test Courier','approved')
on conflict(user_id) do update set approval_status='approved';

insert into public.delivery_pricing_rules(
 id,organization_id,trip_type,base_fee_egp,price_per_km_egp,minimum_fee_egp,is_active
) values (
 'b5000000-0000-4000-8000-000000000011',null,'in_city',0,7,0,false
) on conflict(id) do nothing;

insert into public.service_requests(
 id,organization_id,created_by,request_type,title,details,city,status,is_public
) values
 ('b3000000-0000-4000-8000-000000000011','b2000000-0000-4000-8000-000000000011',
  'b1000000-0000-4000-8000-000000000012','delivery','Valid quote snapshot','Disposable test','القاهرة','in_progress',false),
 ('b3000000-0000-4000-8000-000000000012','b2000000-0000-4000-8000-000000000011',
  'b1000000-0000-4000-8000-000000000012','delivery','Missing quote snapshot','Disposable test','القاهرة','in_progress',false),
 ('b3000000-0000-4000-8000-000000000013','b2000000-0000-4000-8000-000000000011',
  'b1000000-0000-4000-8000-000000000012','delivery','Expired quote snapshot','Disposable test','القاهرة','in_progress',false)
on conflict(id) do nothing;

insert into public.delivery_route_quotes(
 id,delivery_request_id,organization_id,pricing_rule_id,road_distance_km,delivery_fee_egp,
 quote_created_at,quote_expires_at
) values
 ('b4000000-0000-4000-8000-000000000011','b3000000-0000-4000-8000-000000000011',null,
  'b5000000-0000-4000-8000-000000000011',20,140,now(),now()+interval '1 hour'),
 ('b4000000-0000-4000-8000-000000000013','b3000000-0000-4000-8000-000000000013',null,
  'b5000000-0000-4000-8000-000000000011',20,140,now()-interval '2 hours',now()-interval '1 hour')
on conflict(id) do nothing;

insert into public.platform_delivery_assignments(
 id,delivery_request_id,courier_user_id,status
) values
 ('b6000000-0000-4000-8000-000000000011','b3000000-0000-4000-8000-000000000011',
  'b1000000-0000-4000-8000-000000000011','heading_to_customer'),
 ('b6000000-0000-4000-8000-000000000012','b3000000-0000-4000-8000-000000000012',
  'b1000000-0000-4000-8000-000000000011','heading_to_customer'),
 ('b6000000-0000-4000-8000-000000000013','b3000000-0000-4000-8000-000000000013',
  'b1000000-0000-4000-8000-000000000011','heading_to_customer')
on conflict(id) do nothing;

do $assert$
declare
  v_count integer;
  v_status text;
  v_fee numeric;
  v_distance numeric;
  v_denied boolean:=false;
begin
  select snapshot_status,gross_delivery_fee_egp,road_distance_km
    into v_status,v_fee,v_distance
  from public.platform_courier_delivery_completion_facts
  where assignment_id='b6000000-0000-4000-8000-000000000011';
  if v_status is distinct from 'awaiting_financial_ledger_validation'
     or v_fee is distinct from 140 or v_distance is distinct from 20 then
    raise exception 'Valid route quote was not snapshotted exactly';
  end if;

  select snapshot_status into v_status
  from public.platform_courier_delivery_completion_facts
  where assignment_id='b6000000-0000-4000-8000-000000000012';
  if v_status is distinct from 'missing_route_quote' then
    raise exception 'Missing quote must be flagged for review';
  end if;

  select snapshot_status into v_status
  from public.platform_courier_delivery_completion_facts
  where assignment_id='b6000000-0000-4000-8000-000000000013';
  if v_status is distinct from 'quote_expired_at_assignment' then
    raise exception 'Expired quote must be flagged for review';
  end if;

  update public.platform_delivery_assignments
  set status='delivered',delivered_at=now()
  where id in (
   'b6000000-0000-4000-8000-000000000011',
   'b6000000-0000-4000-8000-000000000012',
   'b6000000-0000-4000-8000-000000000013'
  );

  update public.platform_delivery_assignments
  set status='delivered'
  where id='b6000000-0000-4000-8000-000000000011';

  select count(*) into v_count
  from public.platform_courier_delivery_completion_facts
  where assignment_id in (
   'b6000000-0000-4000-8000-000000000011',
   'b6000000-0000-4000-8000-000000000012',
   'b6000000-0000-4000-8000-000000000013'
  );
  if v_count<>3 then raise exception 'Expected exactly one completion fact per assignment'; end if;

  select count(*) into v_count
  from public.platform_courier_wallet_ledger
  where delivery_request_id in (
   'b3000000-0000-4000-8000-000000000011',
   'b3000000-0000-4000-8000-000000000012',
   'b3000000-0000-4000-8000-000000000013'
  );
  if v_count<>0 then raise exception 'Snapshot proposal must not post wallet entries'; end if;

  begin
    update public.platform_courier_delivery_completion_facts
    set gross_delivery_fee_egp=999
    where assignment_id='b6000000-0000-4000-8000-000000000011';
  exception when others then v_denied:=true;
  end;
  if not v_denied then raise exception 'Completion fact mutation unexpectedly succeeded'; end if;

  v_denied:=false;
  begin
    delete from public.platform_courier_delivery_completion_facts
    where assignment_id='b6000000-0000-4000-8000-000000000011';
  exception when others then v_denied:=true;
  end;
  if not v_denied then raise exception 'Completion fact deletion unexpectedly succeeded'; end if;

  v_denied:=false;
  begin
    update public.platform_delivery_assignments
    set quoted_delivery_fee_egp=999
    where id='b6000000-0000-4000-8000-000000000011';
  exception when others then v_denied:=true;
  end;
  if not v_denied then raise exception 'Assignment quote snapshot mutation unexpectedly succeeded'; end if;
end
$assert$;

rollback;
