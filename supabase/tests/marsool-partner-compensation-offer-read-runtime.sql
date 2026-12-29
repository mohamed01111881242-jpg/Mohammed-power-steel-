-- Runtime authorization and data-minimization test for partner offer retrieval.
\set ON_ERROR_STOP on
begin;

insert into auth.users(id) values
 ('95110000-0000-4000-8000-000000000001'),
 ('95110000-0000-4000-8000-000000000002'),
 ('95110000-0000-4000-8000-000000000003')
on conflict(id) do nothing;

insert into public.marsool_courier_profiles(user_id,courier_kind,approval_status,account_status)
values
 ('95110000-0000-4000-8000-000000000001','freelance','approved','active'),
 ('95110000-0000-4000-8000-000000000002','freelance','approved','active'),
 ('95110000-0000-4000-8000-000000000003','freelance','approved','active')
on conflict(user_id) do nothing;

insert into public.marsool_delivery_requests(id,customer_user_id,request_status,origin_snapshot,destination_snapshot,idempotency_key)
values ('96110000-0000-4000-8000-000000000001','95110000-0000-4000-8000-000000000001','accepted',
 '{"address":"PRIMARY-PRIVATE-ORIGIN"}','{"address":"PRIMARY-PRIVATE-DESTINATION"}','partner-read-rpc-request')
on conflict(id) do nothing;

insert into public.marsool_dispatch_assignments(id,request_id,courier_user_id,courier_kind,assignment_status,expires_at,idempotency_key)
values ('97110000-0000-4000-8000-000000000001','96110000-0000-4000-8000-000000000001',
 '95110000-0000-4000-8000-000000000001','freelance','accepted',now()+interval '1 hour','partner-read-rpc-assignment')
on conflict(id) do nothing;

insert into public.marsool_partner_assistance(
 id,request_id,primary_assignment_id,primary_courier_user_id,requested_reason,assistance_status,
 selected_partner_user_id,selected_by_support_user_id,offered_at,offer_expires_at,idempotency_key
) values (
 '98110000-0000-4000-8000-000000000001','96110000-0000-4000-8000-000000000001',
 '97110000-0000-4000-8000-000000000001','95110000-0000-4000-8000-000000000001',
 'Runtime read RPC test','offered','95110000-0000-4000-8000-000000000002',
 '95110000-0000-4000-8000-000000000001',now(),now()+interval '1 hour','partner-read-rpc-assistance'
) on conflict(id) do nothing;

insert into public.marsool_partner_assistance_offers(
 id,assistance_id,partner_user_id,offer_version,amount,currency_code,terms_snapshot,expires_at,created_by,idempotency_key
) values (
 '99110000-0000-4000-8000-000000000001','98110000-0000-4000-8000-000000000001',
 '95110000-0000-4000-8000-000000000002',1,85,'EGP',
 '{"schema_version":1,"offer_version":1,"amount":85,"currency_code":"EGP","support_terms":{"task":"carry heavy parcel"}}',
 now()+interval '1 hour','95110000-0000-4000-8000-000000000001','partner-read-rpc-offer'
) on conflict(id) do nothing;

set local role authenticated;
select set_config('request.jwt.claim.sub','95110000-0000-4000-8000-000000000002',true);
do $authorized$
declare v jsonb;
begin
 v:=public.marsool_partner_get_compensation_offer('98110000-0000-4000-8000-000000000001');
 if v->>'offer_id'<>'99110000-0000-4000-8000-000000000001'
 or v->>'offer_version'<>'1' or v->>'amount'<>'85'
 or v->>'currency_code'<>'EGP' or v->'terms'->'support_terms'->>'task'<>'carry heavy parcel' then
  raise exception 'Invited partner did not receive the exact offer terms';
 end if;
 if v ? 'origin_snapshot' or v ? 'destination_snapshot' or v ? 'origin' or v ? 'destination' then
  raise exception 'Read RPC leaked request address fields';
 end if;
end
$authorized$;

select set_config('request.jwt.claim.sub','95110000-0000-4000-8000-000000000003',true);
do $unauthorized$
begin
 begin
  perform public.marsool_partner_get_compensation_offer('98110000-0000-4000-8000-000000000001');
  raise exception 'Uninvited courier read another partner offer';
 exception when insufficient_privilege then
  null;
 end;
end
$unauthorized$;

rollback;
