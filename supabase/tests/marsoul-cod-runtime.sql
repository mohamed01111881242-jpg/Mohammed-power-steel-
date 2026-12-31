-- Runtime COD, custody and restaurant-remittance acceptance test.
-- Runs only on the disposable Supabase database created by CI and rolls back all fixtures.
begin;

do $test$
declare
  v_customer uuid := gen_random_uuid();
  v_courier uuid := gen_random_uuid();
  v_restaurant_user uuid := gen_random_uuid();
  v_outsider uuid := gen_random_uuid();
  v_restaurant uuid := gen_random_uuid();
  v_food_request uuid := gen_random_uuid();
  v_delivery_request uuid := gen_random_uuid();
  v_job uuid;
  v_assignment uuid := gen_random_uuid();
  v_pricing_rule uuid;
  v_code text;
  v_code_hash text;
  v_result jsonb;
  v_custody numeric(12,2);
  v_collection_due numeric(12,2);
  v_earnings numeric(12,2);
  v_rows integer;
  v_blocked boolean;
begin
  -- Auth inserts fire the normal profile bootstrap trigger; all fixtures are transaction-scoped.
  insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,
    raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
  values
    (v_customer,'authenticated','authenticated','marsoul-cod-customer-'||v_customer||'@example.test',
     extensions.crypt('test-password',extensions.gen_salt('bf')),now(),
     '{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"COD Test Customer"}'::jsonb,now(),now()),
    (v_courier,'authenticated','authenticated','marsoul-cod-courier-'||v_courier||'@example.test',
     extensions.crypt('test-password',extensions.gen_salt('bf')),now(),
     '{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"COD Test Courier"}'::jsonb,now(),now()),
    (v_restaurant_user,'authenticated','authenticated','marsoul-cod-restaurant-'||v_restaurant_user||'@example.test',
     extensions.crypt('test-password',extensions.gen_salt('bf')),now(),
     '{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"COD Test Restaurant"}'::jsonb,now(),now()),
    (v_outsider,'authenticated','authenticated','marsoul-cod-outsider-'||v_outsider||'@example.test',
     extensions.crypt('test-password',extensions.gen_salt('bf')),now(),
     '{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"COD Test Outsider"}'::jsonb,now(),now());

  update public.profiles set phone='01000000001' where id=v_customer;
  perform set_config('request.jwt.claim.sub',v_restaurant_user::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_restaurant_user,'role','authenticated')::text,true);
  insert into public.organizations(id,name,account_type,city,created_by)
  values(v_restaurant,'Marsoul COD Runtime Test Restaurant','restaurant','العبور',v_restaurant_user);
  -- The first owner membership is allowed by the real subscription guard for the organization creator.
  insert into public.memberships(organization_id,user_id,member_role)
  values(v_restaurant,v_restaurant_user,'owner') on conflict do nothing;

  -- Request fixtures are created in the restaurant tenant context so the live plan guard is exercised.
  perform set_config('request.jwt.claim.sub',v_restaurant_user::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_restaurant_user,'role','authenticated')::text,true);
  insert into public.service_requests(id,organization_id,created_by,request_type,title,details,city,status,targeted_provider_organization_id)
  values(v_food_request,v_restaurant,v_customer,'food_order','طلب طعام للاختبار','COD runtime test','العبور','open',v_restaurant);
  insert into public.restaurant_order_items(
    request_id,restaurant_organization_id,item_name,variant_name,quantity,unit_price_egp,extras_total_egp,line_total_egp,addons
  ) values
    (v_food_request,v_restaurant,'وجبة اختبار','كبير',1,100,10,110,'[]'::jsonb),
    (v_food_request,v_restaurant,'مشروب اختبار','أساسي',2,20,0,40,'[]'::jsonb);

  -- Some deployments create the delivery child as part of the food-order flow; reuse it if present.
  select id into v_delivery_request
  from public.service_requests
  where parent_request_id=v_food_request and request_type='delivery'
  limit 1;
  if v_delivery_request is null then
    insert into public.service_requests(id,organization_id,created_by,request_type,title,details,city,status,parent_request_id)
    values(v_delivery_request,v_restaurant,v_customer,'delivery','توصيل طلب طعام للاختبار','COD delivery child','العبور','open',v_food_request);
  end if;

  insert into public.delivery_route_details(
    delivery_request_id,created_by,trip_type,pickup_address,pickup_latitude,pickup_longitude,
    dropoff_address,dropoff_latitude,dropoff_longitude,road_distance_meters,road_duration_seconds,dropoff_city
  ) values (
    v_delivery_request,v_customer,'in_city','مطعم الاختبار',30.15,31.47,
    'عنوان العميل للاختبار',30.16,31.48,1800,420,'العبور')
    on conflict(delivery_request_id) do update set
    created_by=excluded.created_by,trip_type=excluded.trip_type,
    pickup_address=excluded.pickup_address,pickup_latitude=excluded.pickup_latitude,pickup_longitude=excluded.pickup_longitude,
    dropoff_address=excluded.dropoff_address,dropoff_latitude=excluded.dropoff_latitude,dropoff_longitude=excluded.dropoff_longitude,
    road_distance_meters=excluded.road_distance_meters,road_duration_seconds=excluded.road_duration_seconds,
    dropoff_city=excluded.dropoff_city;

  insert into public.marsoul_courier_profiles(user_id,display_name,phone,service_cities,approval_status)
  values(v_courier,'مندوب اختبار COD','01000000002',array['العبور'],'approved');
  insert into public.marsoul_courier_wallet_ledger(
    courier_user_id,account_type,entry_type,amount_egp,idempotency_key,description
  ) values(v_courier,'custody','adjustment',500,
    'marsoul:cod-runtime:'||v_courier::text||':opening-float','Disposable test opening custody float');

  select id into v_pricing_rule
  from public.marsoul_pricing_rules
  where trip_type='intra_city' and is_active
  order by version desc limit 1;

  insert into public.marsoul_jobs(
    source_request_id,trip_type,road_distance_km,pricing_rule_id,delivery_fee_egp,
    customer_approved_fee_egp,customer_user_id,quote_valid,route_change_delta_fee_egp,
    pickup_city,pickup_address,pickup_latitude,pickup_longitude,
    dropoff_city,dropoff_address,dropoff_latitude,dropoff_longitude,created_by,status
  ) values (
    v_delivery_request,'intra_city',1.8,v_pricing_rule,20,
    20,v_customer,true,20,
    'العبور','مطعم الاختبار',30.15,31.47,
    'العبور','عنوان العميل للاختبار',30.16,31.48,v_restaurant_user,'assigned'
  );
  v_job := (select id from public.marsoul_jobs where source_request_id=v_delivery_request limit 1);

  select cod_order_total_egp into v_custody
  from public.marsoul_jobs where id=v_job;
  if v_custody<>150 then
    raise exception 'COD snapshot expected 150 EGP, got %',v_custody;
  end if;

  insert into public.marsoul_delivery_assignments(id,job_id,courier_user_id,status,accepted_at)
  values(v_assignment,v_job,v_courier,'heading_to_pickup',now());

  perform set_config('request.jwt.claim.sub',v_courier::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_courier,'role','authenticated')::text,true);

  v_blocked:=false;
  begin
    perform public.marsoul_update_job_status(v_assignment,'picked_up');
  exception when others then
    v_blocked:=true;
  end;
  if not v_blocked then raise exception 'Pickup was allowed before restaurant prepayment'; end if;

  v_result:=public.marsoul_courier_pay_restaurant(v_assignment);
  if v_result->>'status'<>'restaurant_paid' or (v_result->>'cod_order_total_egp')::numeric<>150 then
    raise exception 'Restaurant prepayment did not return the expected COD snapshot: %',v_result;
  end if;
  v_result:=public.marsoul_courier_pay_restaurant(v_assignment);
  if v_result->>'status'<>'already_paid' then
    raise exception 'Repeated restaurant payment must be idempotent: %',v_result;
  end if;

  select count(*) into v_rows
  from public.marsoul_courier_wallet_ledger
  where job_id=v_job and entry_type='restaurant_payment';
  if v_rows<>1 then raise exception 'Restaurant payment ledger must contain exactly one debit, got %',v_rows; end if;

  perform public.marsoul_update_job_status(v_assignment,'picked_up');
  perform public.marsoul_update_job_status(v_assignment,'heading_to_customer');

  perform set_config('request.jwt.claim.sub',v_customer::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_customer,'role','authenticated')::text,true);
  v_result:=public.marsoul_customer_issue_delivery_code(v_job);
  v_code:=v_result->>'delivery_code';
  if length(coalesce(v_code,''))<>6 then raise exception 'Customer delivery proof code was not issued'; end if;

  perform set_config('request.jwt.claim.sub',v_courier::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_courier,'role','authenticated')::text,true);
  select delivery_proof_code_hash into v_code_hash from public.marsoul_jobs where id=v_job;
  if v_code_hash not like '$2a$10$%' and v_code_hash not like '$2b$10$%' then
    raise exception 'Delivery proof code must be stored as a bcrypt hash';
  end if;
  v_result:=public.marsoul_courier_submit_delivery_proof(
    v_assignment,case when v_code='000000' then '000001' else '000000' end,20,150);
  if v_result->>'status'<>'invalid_code' or (v_result->>'attempts_remaining')::integer<>4 then
    raise exception 'Incorrect delivery code must be rejected and counted: %',v_result;
  end if;
  v_result:=public.marsoul_courier_submit_delivery_proof(v_assignment,v_code,20,150);
  if v_result->>'status'<>'delivered' or (v_result->>'restaurant_remittance_due_egp')::numeric<>150 then
    raise exception 'COD delivery proof did not create the expected remittance debt: %',v_result;
  end if;

  select coalesce(sum(amount_egp) filter(where account_type='custody'),0),
         coalesce(sum(amount_egp) filter(where account_type='collection_due'),0),
         coalesce(sum(amount_egp) filter(where account_type='earnings'),0)
    into v_custody,v_collection_due,v_earnings
  from public.marsoul_courier_wallet_ledger where courier_user_id=v_courier;
  if v_custody<>520 or v_collection_due<>150 or v_earnings<>21 then
    raise exception 'Unexpected separated balances after COD collection: custody %, collection due %, earnings %',
      v_custody,v_collection_due,v_earnings;
  end if;

  v_blocked:=false;
  begin
    perform public.marsoul_courier_submit_delivery_proof(v_assignment,v_code,20,150);
  exception when others then
    v_blocked:=true;
  end;
  if not v_blocked then raise exception 'Repeated delivery proof was not rejected'; end if;

  perform set_config('request.jwt.claim.sub',v_outsider::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_outsider,'role','authenticated')::text,true);
  select count(*) into v_rows from public.marsoul_restaurant_list_pending_cod_remittances();
  if v_rows<>0 then raise exception 'Unrelated tenant can see restaurant COD remittances'; end if;
  v_blocked:=false;
  begin
    perform public.marsoul_restaurant_confirm_cod_remittance(v_job);
  exception when others then
    v_blocked:=true;
  end;
  if not v_blocked then raise exception 'Unrelated tenant was allowed to confirm restaurant remittance'; end if;

  perform set_config('request.jwt.claim.sub',v_restaurant_user::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_restaurant_user,'role','authenticated')::text,true);
  select count(*) into v_rows
  from public.marsoul_restaurant_list_pending_cod_remittances()
  where job_id=v_job and restaurant_organization_id=v_restaurant;
  if v_rows<>1 then raise exception 'Restaurant manager cannot see its own COD remittance'; end if;

  v_result:=public.marsoul_restaurant_confirm_cod_remittance(v_job);
  if v_result->>'status'<>'confirmed' then raise exception 'Restaurant remittance confirmation failed: %',v_result; end if;
  v_result:=public.marsoul_restaurant_confirm_cod_remittance(v_job);
  if v_result->>'status'<>'already_confirmed' then raise exception 'Repeated restaurant confirmation must be idempotent'; end if;

  perform set_config('request.jwt.claim.sub',v_courier::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_courier,'role','authenticated')::text,true);
  select coalesce(sum(amount_egp) filter(where account_type='custody'),0),
         coalesce(sum(amount_egp) filter(where account_type='collection_due'),0)
    into v_custody,v_collection_due
  from public.marsoul_courier_wallet_ledger where courier_user_id=v_courier;
  if v_custody<>370 or v_collection_due<>0 then
    raise exception 'Restaurant receipt must reduce custody and collection debt exactly once: custody %, due %',
      v_custody,v_collection_due;
  end if;
end;
$test$;

rollback;
