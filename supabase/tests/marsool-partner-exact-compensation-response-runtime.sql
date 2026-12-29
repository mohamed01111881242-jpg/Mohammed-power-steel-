-- Runtime: exact version, partner binding, idempotency, decline and expiry.
\set ON_ERROR_STOP on
begin;
insert into auth.users(id) values
 ('95200000-0000-4000-8000-000000000001'),
 ('95200000-0000-4000-8000-000000000002'),
 ('95200000-0000-4000-8000-000000000003')
on conflict(id) do nothing;
insert into public.marsool_courier_profiles(user_id,courier_kind,approval_status,account_status) values
 ('95200000-0000-4000-8000-000000000001','freelance','approved','active'),
 ('95200000-0000-4000-8000-000000000002','freelance','approved','active'),
 ('95200000-0000-4000-8000-000000000003','freelance','approved','active')
on conflict(user_id) do nothing;

insert into public.marsool_delivery_requests(id,customer_user_id,request_status,origin_snapshot,destination_snapshot,idempotency_key) values
 ('96200000-0000-4000-8000-000000000001','95200000-0000-4000-8000-000000000003','accepted','{}','{}','exact-response-request-1'),
 ('96200000-0000-4000-8000-000000000002','95200000-0000-4000-8000-000000000003','accepted','{}','{}','exact-response-request-2'),
 ('96200000-0000-4000-8000-000000000003','95200000-0000-4000-8000-000000000003','accepted','{}','{}','exact-response-request-3')
on conflict(id) do nothing;
insert into public.marsool_dispatch_assignments(id,request_id,courier_user_id,courier_kind,assignment_status,expires_at,idempotency_key) values
 ('97200000-0000-4000-8000-000000000001','96200000-0000-4000-8000-000000000001','95200000-0000-4000-8000-000000000001','freelance','accepted',now()+interval '1 hour','exact-response-assignment-1'),
 ('97200000-0000-4000-8000-000000000002','96200000-0000-4000-8000-000000000002','95200000-0000-4000-8000-000000000001','freelance','accepted',now()+interval '1 hour','exact-response-assignment-2'),
 ('97200000-0000-4000-8000-000000000003','96200000-0000-4000-8000-000000000003','95200000-0000-4000-8000-000000000001','freelance','accepted',now()+interval '1 hour','exact-response-assignment-3')
on conflict(id) do nothing;
insert into public.marsool_partner_assistance(id,request_id,primary_assignment_id,primary_courier_user_id,requested_reason,assistance_status,selected_partner_user_id,selected_by_support_user_id,offered_at,offer_expires_at,idempotency_key) values
 ('98200000-0000-4000-8000-000000000001','96200000-0000-4000-8000-000000000001','97200000-0000-4000-8000-000000000001','95200000-0000-4000-8000-000000000001','exact response accept','offered','95200000-0000-4000-8000-000000000002','95200000-0000-4000-8000-000000000001',now(),now()+interval '1 hour','exact-response-assist-1'),
 ('98200000-0000-4000-8000-000000000002','96200000-0000-4000-8000-000000000002','97200000-0000-4000-8000-000000000001','95200000-0000-4000-8000-000000000001','exact response decline','offered','95200000-0000-4000-8000-000000000002','95200000-0000-4000-8000-000000000001',now(),now()+interval '1 hour','exact-response-assist-2'),
 ('98200000-0000-4000-8000-000000000003','96200000-0000-4000-8000-000000000003','97200000-0000-4000-8000-000000000001','95200000-0000-4000-8000-000000000001','exact response expired','offered','95200000-0000-4000-8000-000000000002','95200000-0000-4000-8000-000000000001',now()-interval '2 hours',now()-interval '1 hour','exact-response-assist-3')
on conflict(id) do nothing;
insert into public.marsool_partner_assistance_offers(id,assistance_id,partner_user_id,offer_version,amount,currency_code,terms_snapshot,offer_status,expires_at,created_at,created_by,idempotency_key) values
 ('99200000-0000-4000-8000-000000000001','98200000-0000-4000-8000-000000000001','95200000-0000-4000-8000-000000000002',1,95,'EGP','{"schema_version":1,"offer_version":1,"amount":95,"currency_code":"EGP","support_terms":{"task":"carry"}}','offered',now()+interval '1 hour',now()-interval '1 minute','95200000-0000-4000-8000-000000000001','exact-response-offer-1'),
 ('99200000-0000-4000-8000-000000000002','98200000-0000-4000-8000-000000000002','95200000-0000-4000-8000-000000000002',2,110,'EGP','{"schema_version":1,"offer_version":2,"amount":110,"currency_code":"EGP","support_terms":{"task":"lift"}}','offered',now()+interval '1 hour',now()-interval '1 minute','95200000-0000-4000-8000-000000000001','exact-response-offer-2'),
 ('99200000-0000-4000-8000-000000000003','98200000-0000-4000-8000-000000000002','95200000-0000-4000-8000-000000000002',3,120,'EGP','{"schema_version":1,"offer_version":3,"amount":120,"currency_code":"EGP","support_terms":{"task":"alternate"}}','declined',now()+interval '1 hour',now()-interval '1 minute','95200000-0000-4000-8000-000000000001','exact-response-offer-2-v3'),
 ('99200000-0000-4000-8000-000000000004','98200000-0000-4000-8000-000000000003','95200000-0000-4000-8000-000000000002',1,70,'EGP','{"schema_version":1,"offer_version":1,"amount":70,"currency_code":"EGP","support_terms":{"task":"expired"}}','offered',now()-interval '1 hour',now()-interval '2 hours','95200000-0000-4000-8000-000000000001','exact-response-offer-3');

set local role authenticated;
select set_config('request.jwt.claim.sub','95200000-0000-4000-8000-000000000002',true);
do $exact$
declare r jsonb;
begin
 begin
  perform public.marsool_partner_respond_compensation_offer('99200000-0000-4000-8000-000000000002',3,true,'wrong-version-key');
  raise exception 'Mismatched offer version unexpectedly accepted';
 exception when others then
  if sqlerrm='Mismatched offer version unexpectedly accepted' then raise; end if;
 end;
 r:=public.marsool_partner_respond_compensation_offer('99200000-0000-4000-8000-000000000001',1,true,'exact-accept-key-0001');
 if r->>'status'<>'customer_approval_pending' or r->>'customer_consent_required'<>'true' then
  raise exception 'Partner acceptance must wait for explicit customer consent before address release';
 end if;
 r:=public.marsool_partner_get_compensation_offer('98200000-0000-4000-8000-000000000001');
 if (r->>'amount')::numeric is distinct from 95::numeric
   or r->>'offer_id'<>'99200000-0000-4000-8000-000000000001'
   or r->>'status'<>'accepted' then
  raise exception 'Partner read RPC did not return the exact accepted amount/version';
 end if;
 r:=public.marsool_partner_respond_compensation_offer('99200000-0000-4000-8000-000000000001',1,true,'exact-accept-key-0001');
 if r->>'replayed'<>'true' then raise exception 'Exact response retry was not idempotent'; end if;
 begin
  perform public.marsool_partner_respond_compensation_offer('99200000-0000-4000-8000-000000000001',1,false,'exact-accept-key-0001');
  raise exception 'Opposite decision reused the same idempotency key';
 exception when others then
  if sqlerrm='Opposite decision reused the same idempotency key' then raise; end if;
 end;
 r:=public.marsool_partner_respond_compensation_offer('99200000-0000-4000-8000-000000000004',1,true,'expired-offer-key-0001');
 if r->>'status'<>'expired' then raise exception 'Expired offer was not rejected/expired'; end if;
 r:=public.marsool_partner_respond_compensation_offer('99200000-0000-4000-8000-000000000002',2,false,'exact-decline-key-0001');
 if r->>'status'<>'declined' then raise exception 'Exact offer decline failed'; end if;
end
$exact$;
rollback;
