-- Disposable runtime regression for Marsool partner start/end participation.
-- CI inventory refresh: keep this regression in the full disposable replay suite.
\set ON_ERROR_STOP on
begin;

insert into auth.users(id) values
 ('95000000-0000-4000-8000-000000000001'),
 ('95000000-0000-4000-8000-000000000002'),
 ('95000000-0000-4000-8000-000000000003')
on conflict (id) do nothing;

insert into public.marsool_courier_profiles(user_id,courier_kind,approval_status,account_status)
values
 ('95000000-0000-4000-8000-000000000001','freelance','approved','active'),
 ('95000000-0000-4000-8000-000000000002','freelance','approved','active'),
 ('95000000-0000-4000-8000-000000000003','freelance','approved','active')
on conflict (user_id) do nothing;

insert into public.marsool_delivery_requests(
 id,customer_user_id,request_status,origin_snapshot,destination_snapshot,idempotency_key
) values (
 '96000000-0000-4000-8000-000000000001',
 '95000000-0000-4000-8000-000000000003',
 'accepted','{"address":"Origin fixture"}'::jsonb,'{"address":"Destination fixture"}'::jsonb,
 'partner-start-end-request-fixture'
) on conflict (id) do nothing;

insert into public.marsool_delivery_requests(
 id,customer_user_id,request_status,origin_snapshot,destination_snapshot,idempotency_key
) values (
 '96000000-0000-4000-8000-000000000002',
 '95000000-0000-4000-8000-000000000003',
 'accepted','{"address":"Origin fixture 2"}'::jsonb,'{"address":"Destination fixture 2"}'::jsonb,
 'partner-start-end-request-fixture-2'
) on conflict (id) do nothing;

insert into public.marsool_dispatch_assignments(
 id,request_id,courier_user_id,courier_kind,assignment_status,expires_at,idempotency_key
) values
 (
 '97000000-0000-4000-8000-000000000001',
 '96000000-0000-4000-8000-000000000001',
 '95000000-0000-4000-8000-000000000001',
 'freelance','accepted',now()+interval '1 hour','partner-start-end-primary-assignment'
 ),
 (
 '97000000-0000-4000-8000-000000000002',
 '96000000-0000-4000-8000-000000000002',
 '95000000-0000-4000-8000-000000000001',
 'freelance','accepted',now()+interval '1 hour','partner-start-end-primary-assignment-2'
 ) on conflict (id) do nothing;

insert into public.marsool_partner_assistance(
 id,request_id,primary_assignment_id,primary_courier_user_id,requested_reason,
 assistance_status,selected_partner_user_id,offered_at,offer_expires_at,accepted_at,
 addresses_revealed_at,idempotency_key
) values (
 '98000000-0000-4000-8000-000000000001',
 '96000000-0000-4000-8000-000000000001',
 '97000000-0000-4000-8000-000000000001',
 '95000000-0000-4000-8000-000000000001',
 'Disposable assistance start/end lifecycle fixture',
 'accepted','95000000-0000-4000-8000-000000000002',
 now()-interval '1 minute',now()+interval '1 hour',now()-interval '30 seconds',
 now()-interval '10 seconds','partner-start-end-assistance-fixture'
) on conflict (id) do nothing;

-- Model a completed, exact partner-accepted offer and the customer's explicit approval.
-- This fixture represents the state reached only after the customer-consent RPC succeeds.
insert into public.marsool_partner_assistance_offers(
 id,assistance_id,partner_user_id,offer_version,amount,currency_code,terms_snapshot,
 offer_status,expires_at,created_by,idempotency_key,accepted_at
) values (
 '98500000-0000-4000-8000-000000000001',
 '98000000-0000-4000-8000-000000000001',
 '95000000-0000-4000-8000-000000000002',
 1,85.00,'EGP',
 '{"schema_version":1,"offer_version":1,"amount":85.00,"currency_code":"EGP","support_terms":{"reason":"large shipment"}}'::jsonb,
 'accepted',now()+interval '1 hour',
 '95000000-0000-4000-8000-000000000001',
 'partner-start-end-approved-offer-fixture',now()-interval '20 seconds'
) on conflict (id) do nothing;

update public.marsool_partner_assistance
set agreed_compensation=85.00,
    currency_code='EGP',
    compensation_snapshot='{"schema_version":1,"offer_version":1,"amount":85.00,"currency_code":"EGP","support_terms":{"reason":"large shipment"}}'::jsonb,
    customer_consent_status='approved',
    customer_approved_at=now()-interval '15 seconds',
    customer_consent_offer_id='98500000-0000-4000-8000-000000000001',
    addresses_revealed_at=now()-interval '10 seconds'
where id='98000000-0000-4000-8000-000000000001';

-- A different assistance row without address release must not be startable.
insert into public.marsool_partner_assistance(
 id,request_id,primary_assignment_id,primary_courier_user_id,requested_reason,
 assistance_status,selected_partner_user_id,offered_at,offer_expires_at,accepted_at,
 idempotency_key
) values (
 '98000000-0000-4000-8000-000000000002',
 '96000000-0000-4000-8000-000000000002',
 '97000000-0000-4000-8000-000000000002',
 '95000000-0000-4000-8000-000000000001',
 'Disposable address guard fixture',
 'accepted','95000000-0000-4000-8000-000000000002',
 now()-interval '1 minute',now()+interval '1 hour',now()-interval '30 seconds',
 'partner-start-end-no-address-fixture'
) on conflict (id) do nothing;

select set_config('request.jwt.claim.sub','95000000-0000-4000-8000-000000000002',true);

select public.marsool_partner_start_assistance(
 '98000000-0000-4000-8000-000000000001','partner-start-fixture-key'
);
select public.marsool_partner_start_assistance(
 '98000000-0000-4000-8000-000000000001','partner-start-fixture-key'
);

do $assert_start$
begin
 if (select assistance_status from public.marsool_partner_assistance
     where id='98000000-0000-4000-8000-000000000001') <> 'active' then
   raise exception 'Partner start did not activate assistance';
 end if;
 if (select count(*) from public.marsool_partner_assistance_events
     where assistance_id='98000000-0000-4000-8000-000000000001'
       and event_type='assistance_started'
       and idempotency_key='partner-start-fixture-key') <> 1 then
   raise exception 'Partner start retry created duplicate audit events';
 end if;
 if (select request_status from public.marsool_delivery_requests
     where id='96000000-0000-4000-8000-000000000001') <> 'accepted' then
   raise exception 'Partner start changed original request status';
 end if;
end
$assert_start$;

do $assert_no_address$
begin
 begin
   perform public.marsool_partner_start_assistance(
     '98000000-0000-4000-8000-000000000002','partner-start-no-address-key'
   );
   raise exception 'Partner start succeeded before address release';
 exception when others then
   if sqlerrm = 'Partner start succeeded before address release' then raise; end if;
 end;
end
$assert_no_address$;

select public.marsool_partner_end_assistance(
 '98000000-0000-4000-8000-000000000001',
 'Assistance task completed safely',
 'partner-end-fixture-key'
);
select public.marsool_partner_end_assistance(
 '98000000-0000-4000-8000-000000000001',
 'Assistance task completed safely',
 'partner-end-fixture-key'
);

do $assert_end$
begin
 if (select assistance_status from public.marsool_partner_assistance
     where id='98000000-0000-4000-8000-000000000001') <> 'ended' then
   raise exception 'Partner end did not close assistance';
 end if;
 if (select end_reason from public.marsool_partner_assistance
     where id='98000000-0000-4000-8000-000000000001') <> 'Assistance task completed safely' then
   raise exception 'Partner end reason was not stored';
 end if;
 if (select count(*) from public.marsool_partner_assistance_events
     where assistance_id='98000000-0000-4000-8000-000000000001'
       and event_type='assistance_ended'
       and idempotency_key='partner-end-fixture-key') <> 1 then
   raise exception 'Partner end retry created duplicate audit events';
 end if;
 if (select request_status from public.marsool_delivery_requests
     where id='96000000-0000-4000-8000-000000000001') <> 'accepted' then
   raise exception 'Partner end changed original request status';
 end if;
end
$assert_end$;

-- Primary courier and unrelated users cannot start/end the partner's participation.
select set_config('request.jwt.claim.sub','95000000-0000-4000-8000-000000000001',true);
do $assert_primary_denied$
begin
 begin
   perform public.marsool_partner_end_assistance(
     '98000000-0000-4000-8000-000000000001',
     'Primary courier must not end partner participation',
     'primary-end-denied-key'
   );
   raise exception 'Primary courier unexpectedly ended partner assistance';
 exception when others then
   if sqlerrm = 'Primary courier unexpectedly ended partner assistance' then raise; end if;
 end;
end
$assert_primary_denied$;

rollback;
