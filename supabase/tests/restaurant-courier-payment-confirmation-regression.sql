-- Disposable PostgreSQL regression only. Run after fixture and proposal SQL.
\set ON_ERROR_STOP on

-- Opening custody balances are entered by the delivery-company owner with a source reference.
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',false);
select public.record_courier_obligation_opening_balance(
 '30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001',
 'custody_debt','delivery_company','30000000-0000-0000-0000-000000000002',
 1000,'opening statement A','opening:A:2026-12-28'
);
select public.record_courier_obligation_opening_balance(
 '30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000002',
 'custody_debt','delivery_company','30000000-0000-0000-0000-000000000002',
 1000,'opening statement B','opening:B:2026-12-28'
);
select public.record_courier_obligation_opening_balance(
 '30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000003',
 'custody_debt','delivery_company','30000000-0000-0000-0000-000000000002',
 100,'opening statement C','opening:C:2026-12-28'
);
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000004',false);
select public.record_courier_obligation_opening_balance(
 '30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001',
 'remittance_debt','platform',null,
 50,'platform remittance opening A','platform-remittance:A:2026-12-28'
);
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',false);
do $$
begin
 begin
  perform public.record_courier_obligation_opening_balance(
   '30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000002',
   'remittance_debt','platform',null,
   50,'unauthorized platform opening','platform:unauthorized:2026'
  );
  raise exception 'FAIL: company owner created a platform creditor balance';
 exception when others then
  if sqlerrm='FAIL: company owner created a platform creditor balance' then raise; end if;
  if position('platform finance administrator access' in lower(sqlerrm))=0 then raise; end if;
 end;
end $$;

-- The same idempotency key returns the original row; a second opening row is prohibited.
do $$
declare a uuid; b uuid;
begin
 a:=public.record_courier_obligation_opening_balance(
  '30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001',
  'custody_debt','delivery_company','30000000-0000-0000-0000-000000000002',
  1000,'opening statement A','opening:A:2026-12-28'
 );
 b:=public.record_courier_obligation_opening_balance(
  '30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001',
  'custody_debt','delivery_company','30000000-0000-0000-0000-000000000002',
  1000,'opening statement A','opening:A:2026-12-28'
 );
 if a<>b then raise exception 'FAIL: opening balance idempotency created another row'; end if;
 begin
  perform public.record_courier_obligation_opening_balance(
   '30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001',
   'custody_debt','delivery_company','30000000-0000-0000-0000-000000000002',
   1000,'duplicate opening statement','opening:A:duplicate-2026'
  );
  raise exception 'FAIL: second opening balance was accepted';
 exception when others then
  if sqlerrm='FAIL: second opening balance was accepted' then raise; end if;
  if position('opening balance already exists' in lower(sqlerrm))=0 then raise; end if;
 end;
end $$;

-- An unrelated user cannot create an opening balance for a delivery company.
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000002',false);
do $$
begin
 begin
  perform public.record_courier_obligation_opening_balance(
   '30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000002',
   'custody_debt','delivery_company','30000000-0000-0000-0000-000000000002',
   50,'unauthorized attempt','unauthorized:opening:2026'
  );
  raise exception 'FAIL: unrelated user created a courier opening balance';
 exception when others then
  if sqlerrm='FAIL: unrelated user created a courier opening balance' then raise; end if;
  if position('company manager access' in lower(sqlerrm))=0 then raise; end if;
 end;
end $$;



-- Financial obligation ledger rows cannot be edited or deleted; corrections require append-only movements.
do $$
declare v_id uuid;
begin
 select id into v_id from public.courier_obligation_ledger
 where courier_user_id='10000000-0000-0000-0000-000000000001'
   and obligation_type='custody_debt' and movement_type='opening_balance';
 begin
  update public.courier_obligation_ledger set amount_egp=999 where id=v_id;
  raise exception 'FAIL: courier obligation ledger row was mutable';
 exception when others then
  if sqlerrm='FAIL: courier obligation ledger row was mutable' then raise; end if;
  if position('append-only' in lower(sqlerrm))=0 then raise; end if;
 end;
 begin
  delete from public.courier_obligation_ledger where id=v_id;
  raise exception 'FAIL: courier obligation ledger row was deletable';
 exception when others then
  if sqlerrm='FAIL: courier obligation ledger row was deletable' then raise; end if;
  if position('append-only' in lower(sqlerrm))=0 then raise; end if;
 end;
end $$;

-- Earnings/payout entries remain in the earnings wallet; custody/remittance balances stay separate.
insert into public.courier_wallet_ledger(
 organization_id,courier_user_id,entry_type,amount_egp,status,description
) values
 ('30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001','earning',150,'posted','test posted earning'),
 ('30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001','bonus',20,'pending_review','test pending bonus');
insert into public.courier_payout_requests(
 organization_id,courier_user_id,amount_egp,status
) values
 ('30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001',30,'pending');

select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',false);
do $$
declare v jsonb;
begin
 v:=public.get_my_courier_three_balance_summary('30000000-0000-0000-0000-000000000002');
 if (v->>'custody_debt_egp')::numeric<>1000
    or (v->>'remittance_debt_egp')::numeric<>50
    or (v->>'earnings_balance_egp')::numeric<>150
    or (v->>'pending_earnings_egp')::numeric<>20
    or (v->>'payout_reserved_egp')::numeric<>30
    or (v->>'available_for_payout_egp')::numeric<>120 then
  raise exception 'FAIL: three-balance summary did not keep custody, remittance and earnings separate: %',v;
 end if;
end $$;

-- The first courier action is only a preview: it returns the restaurant amount but creates no payment request.
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',false);
do $$
declare v jsonb; n integer;
begin
 if not public.can_request_restaurant_courier_payment('50000000-0000-0000-0000-000000000001') then
  raise exception 'FAIL: assigned courier cannot access restaurant payment action';
 end if;
 v:=public.get_restaurant_courier_payment_preview('50000000-0000-0000-0000-000000000001');
 if v->>'status'<>'preview' or (v->>'amount_egp')::numeric<>300
    or v->>'restaurant_name'<>'Test Restaurant' then
  raise exception 'FAIL: restaurant payment preview mismatch: %',v;
 end if;
 if coalesce((v->>'customer_details_released')::boolean,true)
    or v ? 'contact_name' or v ? 'contact_phone' or v ? 'dropoff_address' then
  raise exception 'FAIL: payment preview leaked customer details';
 end if;
 select count(*) into n from public.restaurant_courier_payments
 where delivery_request_id='50000000-0000-0000-0000-000000000001';
 if n<>0 then raise exception 'FAIL: preview created a payment request before courier paid'; end if;
end $$;

-- Courier A requests payment. The request is pending and must not debit the wallet.
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',false);
create temp table test_payment_a as
select public.request_restaurant_courier_payment(
 '50000000-0000-0000-0000-000000000001','payment-key-A-0001','cash'
) as result;

do $$
declare v jsonb;
begin
 v:=public.get_restaurant_courier_payment_preview('50000000-0000-0000-0000-000000000001');
 if v->>'status'<>'pending_restaurant_confirmation' or (v->>'amount_egp')::numeric<>300 then
  raise exception 'FAIL: preview after request should show pending restaurant confirmation';
 end if;
 if v ? 'contact_name' or v ? 'contact_phone' or v ? 'dropoff_address' then
  raise exception 'FAIL: pending payment preview leaked customer details';
 end if;
end $$;

do $$
declare v jsonb; v_balance numeric(12,2); v_id uuid;
begin
 select result into v from test_payment_a;
 v_id := (v->>'payment_id')::uuid;
 if v->>'status'<>'pending_restaurant_confirmation' or (v->>'amount_egp')::numeric<>300 then
  raise exception 'FAIL: courier payment request expected pending/300, got status=% amount=% result=%',v->>'status',v->>'amount_egp',v;
 end if;
 if v ? 'contact_name' or v ? 'contact_phone' or v ? 'dropoff_address' or v ? 'dropoff_latitude' or v ? 'dropoff_longitude' then
  raise exception 'FAIL: payment request leaked customer handoff details';
 end if;
 select sum(amount_egp) into v_balance from public.courier_obligation_ledger
 where courier_user_id='10000000-0000-0000-0000-000000000001' and obligation_type='custody_debt';
 if v_balance<>1000 then raise exception 'FAIL: pending request changed custody balance'; end if;
 if (select count(*) from public.restaurant_courier_payment_events where payment_id=v_id and event_type='requested')<>1 then
  raise exception 'FAIL: request audit event missing or duplicated';
 end if;
end $$;

-- The courier who requested payment cannot confirm their own payment.
do $$
begin
 begin
  perform public.review_restaurant_courier_payment(
   (select (result->>'payment_id')::uuid from test_payment_a),'confirmed',null
  );
  raise exception 'FAIL: courier confirmed their own restaurant payment';
 exception when others then
  if sqlerrm='FAIL: courier confirmed their own restaurant payment' then raise; end if;
  if position('courier cannot confirm' in lower(sqlerrm))=0 then raise; end if;
 end;
end $$;

-- Exact customer destination must remain hidden while payment is pending.
do $$
begin
 begin
  perform public.get_delivery_handoff('50000000-0000-0000-0000-000000000001');
  raise exception 'FAIL: courier received customer details before restaurant confirmation';
 exception when others then
  if sqlerrm='FAIL: courier received customer details before restaurant confirmation' then raise; end if;
  if position('customer details' in lower(sqlerrm))=0 then raise; end if;
 end;
end $$;

-- Retrying same key and a second key while a request is active return the same payment.
do $$
declare a jsonb; b jsonb;
begin
 a:=public.request_restaurant_courier_payment('50000000-0000-0000-0000-000000000001','payment-key-A-0001','cash');
 b:=public.request_restaurant_courier_payment('50000000-0000-0000-0000-000000000001','payment-key-A-0002','cash');
 if a->>'payment_id'<>b->>'payment_id' then raise exception 'FAIL: active payment retry created a duplicate'; end if;
end $$;

-- The restaurant inbox lists only its own pending payment, with no customer handoff data.
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',false);
do $$
declare v jsonb; v_payment_id uuid;
begin
 v:=public.get_restaurant_pending_courier_payments('30000000-0000-0000-0000-000000000001');
 v_payment_id:=(select (result->>'payment_id')::uuid from test_payment_a);
 if jsonb_array_length(v)<>1 or v->0->>'payment_id'<>v_payment_id::text then
  raise exception 'FAIL: restaurant inbox did not return exactly its pending payment';
 end if;
 if (v->0) ? 'contact_phone' or (v->0) ? 'dropoff_address' or (v->0) ? 'dropoff_latitude' then
  raise exception 'FAIL: restaurant payment inbox returned customer handoff details';
 end if;
end $$;

-- Restaurant manager confirms. Only now the custody debt drops from 1,000 to 700.
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',false);
create temp table test_confirm_a as
select public.review_restaurant_courier_payment(
 (select (result->>'payment_id')::uuid from test_payment_a),'confirmed',null
) as result;

do $$
declare v jsonb; v_balance numeric(12,2); v_id uuid;
begin
 select result into v from test_confirm_a;
 v_id := (v->>'payment_id')::uuid;
 if v->>'status'<>'confirmed' or (v->>'amount_egp')::numeric<>300 then
  raise exception 'FAIL: restaurant confirmation did not post';
 end if;
 select sum(amount_egp) into v_balance from public.courier_obligation_ledger
 where courier_user_id='10000000-0000-0000-0000-000000000001' and obligation_type='custody_debt';
 if v_balance<>700 then raise exception 'FAIL: expected custody debt 700, got %',v_balance; end if;
 if (select status from public.restaurant_courier_payments where id=v_id)<>'confirmed' then
  raise exception 'FAIL: payment status not confirmed';
 end if;
end $$;

-- Once restaurant confirmation commits, the assigned courier can fetch the handoff details.
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',false);
do $$
declare v jsonb;
begin
 v:=public.get_delivery_handoff('50000000-0000-0000-0000-000000000001');
 if v->>'contact_name'<>'Customer A' or v->>'dropoff_address'<>'Private address A' then
  raise exception 'FAIL: confirmed payment did not release handoff details to assigned courier';
 end if;
end $$;
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',false);

-- Restaurant confirmation reduces custody only; remittance and earnings remain separate.
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',false);
do $$
declare v jsonb;
begin
 v:=public.get_my_courier_three_balance_summary('30000000-0000-0000-0000-000000000002');
 if (v->>'custody_debt_egp')::numeric<>700
    or (v->>'remittance_debt_egp')::numeric<>50
    or (v->>'earnings_balance_egp')::numeric<>150
    or (v->>'available_for_payout_egp')::numeric<>120 then
  raise exception 'FAIL: restaurant payment confirmation contaminated the other courier balances: %',v;
 end if;
end $$;
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',false);

-- Duplicate restaurant confirmation returns the original result and adds no ledger movement.
do $$
declare v jsonb; n integer;
begin
 v:=public.review_restaurant_courier_payment(
  (select (result->>'payment_id')::uuid from test_payment_a),'confirmed',null
 );
 if v->>'status'<>'confirmed' or v->>'already_confirmed'<>'true' then
  raise exception 'FAIL: duplicate confirmation is not idempotent';
 end if;
 select count(*) into n from public.courier_obligation_ledger
 where source_payment_id=(select (result->>'payment_id')::uuid from test_payment_a)
   and movement_type='restaurant_payment_offset';
 if n<>1 then raise exception 'FAIL: duplicate confirmation created % offset rows',n; end if;
end $$;

-- Courier B: restaurant rejection leaves custody debt unchanged and records the reason.
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000002',false);
create temp table test_payment_b as
select public.request_restaurant_courier_payment(
 '50000000-0000-0000-0000-000000000002','payment-key-B-0001','cash'
) as result;
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',false);
select public.review_restaurant_courier_payment(
 (select (result->>'payment_id')::uuid from test_payment_b),'rejected','لم يستلم المطعم المبلغ'
);
do $$
declare v numeric(12,2);
begin
 select sum(amount_egp) into v from public.courier_obligation_ledger
 where courier_user_id='10000000-0000-0000-0000-000000000002' and obligation_type='custody_debt';
 if v<>1000 then raise exception 'FAIL: rejected payment changed courier debt'; end if;
 if (select status from public.restaurant_courier_payments
     where id=(select (result->>'payment_id')::uuid from test_payment_b))<>'rejected' then
  raise exception 'FAIL: rejected state missing';
 end if;
end $$;

-- Courier C has only 100 EGP custody debt; a 300 EGP confirmation must fail atomically.
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000003',false);
create temp table test_payment_c as
select public.request_restaurant_courier_payment(
 '50000000-0000-0000-0000-000000000003','payment-key-C-0001','cash'
) as result;
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000003',false);
do $$
declare v_id uuid; v_balance numeric(12,2); v_status text;
begin
 v_id := (select (result->>'payment_id')::uuid from test_payment_c);
 begin
  perform public.review_restaurant_courier_payment(v_id,'confirmed',null);
  raise exception 'FAIL: insufficient custody debt was accepted';
 exception when others then
  if sqlerrm='FAIL: insufficient custody debt was accepted' then raise; end if;
  if position('insufficient' in lower(sqlerrm))=0 then raise; end if;
 end;
 select sum(amount_egp) into v_balance from public.courier_obligation_ledger
 where courier_user_id='10000000-0000-0000-0000-000000000003' and obligation_type='custody_debt';
 select status into v_status from public.restaurant_courier_payments where id=v_id;
 if v_balance<>100 or v_status<>'pending_restaurant_confirmation' then
  raise exception 'FAIL: insufficient-balance failure left partial state';
 end if;
end $$;

-- Unrelated user cannot confirm for the restaurant.
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000002',false);
do $$
begin
 begin
  perform public.review_restaurant_courier_payment(
   (select (result->>'payment_id')::uuid from test_payment_c),'confirmed',null
  );
  raise exception 'FAIL: unrelated user was allowed to confirm';
 exception when others then
  if sqlerrm='FAIL: unrelated user was allowed to confirm' then raise; end if;
  if position('access' in lower(sqlerrm))=0 then raise; end if;
 end;
end $$;

select 'PASS: restaurant payment confirmation, wallet offset, rejection, privacy, idempotency and rollback' as result;
