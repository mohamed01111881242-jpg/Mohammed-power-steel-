-- Restaurant-initiated Marsoul dispatch, live GPS estimate, and courier price negotiation.
-- Runs only against the disposable CI Supabase database. All fixtures are rolled back.
begin;
do $test$
declare
  v_restaurant_user uuid:=gen_random_uuid();
  v_customer uuid:=gen_random_uuid();
  v_courier uuid:=gen_random_uuid();
  v_courier2 uuid:=gen_random_uuid();
  v_courier3 uuid:=gen_random_uuid();
  v_courier4 uuid:=gen_random_uuid();
  v_retry_job uuid;
  v_retry_result jsonb;
  v_retry_count integer;
  v_outsider uuid:=gen_random_uuid();
  v_org uuid:=gen_random_uuid();
  v_tariff uuid:=gen_random_uuid();
  v_food_request uuid:=gen_random_uuid();
  v_food_job uuid;
  v_food_assignment uuid;
  v_delivery_request uuid:=gen_random_uuid();
  v_job uuid;
  v_generic_job uuid;
  v_pricing_rule uuid;
  v_assignment uuid;
  v_result jsonb;
  v_rows integer;
  v_fee numeric(12,2);
  v_eta integer;
  v_code text;
  v_customer_reason text;
  v_customer_fee numeric(12,2);
  v_blocked boolean:=false;
begin
  insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,
    raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
  values
    (v_restaurant_user,'authenticated','authenticated','marsoul-dispatch-restaurant-'||v_restaurant_user||'@example.test',
     extensions.crypt('test-password',extensions.gen_salt('bf')),now(),
     '{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Dispatch Restaurant"}'::jsonb,now(),now()),
    (v_customer,'authenticated','authenticated','marsoul-dispatch-customer-'||v_customer||'@example.test',
     extensions.crypt('test-password',extensions.gen_salt('bf')),now(),
     '{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Dispatch Customer"}'::jsonb,now(),now()),
    (v_courier,'authenticated','authenticated','marsoul-dispatch-courier-'||v_courier||'@example.test',
     extensions.crypt('test-password',extensions.gen_salt('bf')),now(),
     '{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Dispatch Courier"}'::jsonb,now(),now()),
    (v_courier2,'authenticated','authenticated','marsoul-dispatch-courier2-'||v_courier2||'@example.test',
     extensions.crypt('test-password',extensions.gen_salt('bf')),now(),
     '{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Dispatch Courier Two"}'::jsonb,now(),now()),
    (v_courier3,'authenticated','authenticated','marsoul-dispatch-courier3-'||v_courier3||'@example.test',
     extensions.crypt('test-password',extensions.gen_salt('bf')),now(),
     '{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Dispatch Courier Three"}'::jsonb,now(),now()),
    (v_courier4,'authenticated','authenticated','marsoul-dispatch-courier4-'||v_courier4||'@example.test',
     extensions.crypt('test-password',extensions.gen_salt('bf')),now(),
     '{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Dispatch Courier Four"}'::jsonb,now(),now()),
    (v_outsider,'authenticated','authenticated','marsoul-dispatch-outsider-'||v_outsider||'@example.test',
     extensions.crypt('test-password',extensions.gen_salt('bf')),now(),
     '{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Dispatch Outsider"}'::jsonb,now(),now());

  insert into public.organizations(id,name,account_type,city,created_by)
  values(v_org,'Marsoul Dispatch Test Restaurant','restaurant','العبور',v_restaurant_user);
  insert into public.memberships(organization_id,user_id,member_role)
  values(v_org,v_restaurant_user,'owner') on conflict do nothing;

  insert into public.marsoul_courier_profiles(user_id,display_name,phone,service_cities,approval_status)
  values(v_courier,'مندوب اختبار التوزيع','01000000002',array['العبور'],'approved');
  insert into public.marsoul_courier_presence(courier_user_id,is_available,latitude,longitude,city,location_permission,last_seen_at)
  values(v_courier,true,30.149,31.469,'العبور','granted',now());
  insert into public.marsoul_courier_profiles(user_id,display_name,phone,service_cities,approval_status)
  values(v_courier2,'مندوب اختبار التوزيع الثاني','01000000005',array['العبور'],'approved');
  insert into public.marsoul_courier_presence(courier_user_id,is_available,latitude,longitude,city,location_permission,last_seen_at)
  values(v_courier2,true,30.151,31.471,'العبور','granted',now());
  insert into public.marsoul_courier_profiles(user_id,display_name,phone,service_cities,approval_status)
  values(v_courier3,'مندوب اختبار التوزيع الثالث','01000000006',array['العبور'],'approved');
  insert into public.marsoul_courier_presence(courier_user_id,is_available,latitude,longitude,city,location_permission,last_seen_at)
  values(v_courier3,true,30.148,31.469,'العبور','granted',now());
  insert into public.marsoul_courier_profiles(user_id,display_name,phone,service_cities,approval_status)
  values(v_courier4,'مندوب اختبار التوزيع الرابع','01000000007',array['العبور'],'approved');
  insert into public.marsoul_courier_presence(courier_user_id,is_available,latitude,longitude,city,location_permission,last_seen_at)
  values(v_courier4,true,30.147,31.469,'العبور','granted',now());

  insert into public.marsoul_zone_tariffs(id,version,city,pickup_area,dropoff_area,label,fee_egp,created_by)
  values(v_tariff,1,'العبور','الحي الأول','الحي الثاني','اختبار الحي الأول إلى الثاني',20,v_restaurant_user);

  perform set_config('request.jwt.claim.sub',v_restaurant_user::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_restaurant_user,'role','authenticated')::text,true);

  v_result:=public.marsoul_restaurant_create_job(
    v_org,'restaurant_standalone',null,'شحنة مستقلة للاختبار',
    'العبور','الحي الأول','عنوان الاستلام الاختباري',30.149,31.469,
    'العبور','الحي الثاني','عنوان التسليم الاختباري',30.151,31.471,
    'مستلم الاختبار','01000000003',v_tariff,now()
  );
  v_job:=(v_result->>'job_id')::uuid;
  if v_job is null or v_result->>'status'<>'ready' then
    raise exception 'Standalone restaurant job was not created: %',v_result;
  end if;
  if (select restaurant_organization_id from public.marsoul_jobs where id=v_job)<>v_org then
    raise exception 'Standalone COD snapshot trigger erased restaurant tenant ownership';
  end if;

  select eta_minutes into v_eta from public.marsoul_restaurant_nearby_couriers(v_job)
  where courier_user_id=v_courier;
  if v_eta is null or v_eta<1 then raise exception 'GPS-based ETA was not calculated'; end if;

  v_result:=public.marsoul_restaurant_dispatch_job(v_job);
  if v_result->>'status'<>'offers_sent' or (v_result->>'offers_sent')::integer<1 then
    raise exception 'Nearby courier offers were not sent: %',v_result;
  end if;
  select id into v_assignment from public.marsoul_delivery_assignments
  where job_id=v_job and courier_user_id=v_courier and status='offered';
  if v_assignment is null then raise exception 'Courier offer assignment is missing'; end if;

  perform set_config('request.jwt.claim.sub',v_courier::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_courier,'role','authenticated')::text,true);
  v_result:=public.marsoul_courier_propose_price(v_assignment,25,'المسافة والانتظار عند الاستلام');
  if v_result->>'status'<>'price_change_requested' then raise exception 'Courier price request failed: %',v_result; end if;

  perform set_config('request.jwt.claim.sub',v_restaurant_user::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_restaurant_user,'role','authenticated')::text,true);
  select pickup_eta_minutes,courier_proposed_fee_egp into v_eta,v_fee
  from public.marsoul_restaurant_list_dispatches(v_org) where job_id=v_job;
  if v_eta is null or v_fee<>25 then raise exception 'Restaurant cannot see current courier ETA and price proposal'; end if;
  v_result:=public.marsoul_restaurant_review_price(v_assignment,true);
  if v_result->>'status'<>'assigned'
     or (v_result->>'fee_egp')::numeric<>25
     or v_result->>'customer_approval_required'<>'false' then
    raise exception 'Restaurant standalone approval should release courier directly: %',v_result;
  end if;
  if (select status from public.marsoul_delivery_assignments where id=v_assignment)<>'accepted'
     or (select customer_approved_fee_egp from public.marsoul_jobs where id=v_job)<>25
     or (select status from public.marsoul_jobs where id=v_job)<>'assigned' then
    raise exception 'Standalone courier did not move after restaurant approved the higher fee';
  end if;

  perform set_config('request.jwt.claim.sub',v_courier::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_courier,'role','authenticated')::text,true);
  perform public.marsoul_update_job_status(v_assignment,'heading_to_pickup');
  perform public.marsoul_update_job_status(v_assignment,'picked_up');

  perform set_config('request.jwt.claim.sub',v_restaurant_user::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_restaurant_user,'role','authenticated')::text,true);
  v_result:=public.marsoul_customer_issue_delivery_code(v_job);
  v_code:=v_result->>'delivery_code';
  if length(coalesce(v_code,''))<>6 then raise exception 'Restaurant could not issue recipient handoff code after pickup'; end if;

  perform set_config('request.jwt.claim.sub',v_courier::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_courier,'role','authenticated')::text,true);
  perform public.marsoul_update_job_status(v_assignment,'heading_to_customer');
  v_result:=public.marsoul_courier_submit_delivery_proof(v_assignment,v_code,0);
  if v_result->>'status'<>'delivered' then raise exception 'Standalone proof-of-delivery failed: %',v_result; end if;

  perform set_config('request.jwt.claim.sub',v_outsider::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_outsider,'role','authenticated')::text,true);
  begin
    perform * from public.marsoul_restaurant_list_dispatches(v_org);
  exception when others then
    v_blocked:=true;
  end;
  if not v_blocked then raise exception 'Unrelated user could list restaurant dispatches'; end if;

  -- A food order requires the customer's explicit approval of the restaurant-selected zone tariff.
  perform set_config('request.jwt.claim.sub',v_restaurant_user::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_restaurant_user,'role','authenticated')::text,true);
  insert into public.service_requests(id,organization_id,created_by,request_type,title,details,city,status,targeted_provider_organization_id)
  values(v_food_request,v_org,v_customer,'food_order','طلب طعام للاختبار','اختبار موافقة أجرة توصيل المطعم','العبور','open',v_org);
  insert into public.restaurant_order_items(
    request_id,restaurant_organization_id,item_name,variant_name,quantity,unit_price_egp,extras_total_egp,line_total_egp,addons
  ) values(v_food_request,v_org,'وجبة اختبار','أساسي',1,100,0,100,'[]'::jsonb);
  insert into public.delivery_handoff_details(
    request_id,contact_name,contact_phone,dropoff_address,dropoff_latitude,dropoff_longitude,dropoff_city,updated_at
  ) values(v_food_request,'عميل الاختبار','01000000004','عنوان العميل الاختباري',30.151,31.471,'العبور',now());

  v_result:=public.marsoul_restaurant_create_job(
    v_org,'food_order',v_food_request,'توصيل طلب طعام للاختبار',
    'العبور','الحي الأول','عنوان المطعم الاختباري',30.149,31.469,
    'العبور','الحي الثاني','سيتم استخدام عنوان العميل المحفوظ',null,null,
    null,null,v_tariff,now()
  );
  v_food_job:=(v_result->>'job_id')::uuid;
  if v_result->>'status'<>'awaiting_customer_approval'
     or (select customer_approved_fee_egp from public.marsoul_jobs where id=v_food_job) is not null then
    raise exception 'Food-order dispatch bypassed the initial customer fee approval';
  end if;
  v_blocked:=false;
  begin
    perform public.marsoul_restaurant_dispatch_job(v_food_job);
  exception when others then
    v_blocked:=true;
  end;
  if not v_blocked then raise exception 'Restaurant dispatched a food order before customer fee approval'; end if;

  perform set_config('request.jwt.claim.sub',v_customer::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_customer,'role','authenticated')::text,true);
  select delivery_fee_egp into v_customer_fee
  from public.marsoul_customer_list_pending_fees() where job_id=v_food_job;
  if not found or v_customer_fee<>20 then
    raise exception 'Food customer cannot see the restaurant delivery quote';
  end if;
  v_result:=public.marsoul_customer_approve_fee(v_food_job,20);
  if v_result->>'status'<>'offers_sent' then raise exception 'Customer approval did not automatically dispatch the food order: %',v_result; end if;

  perform set_config('request.jwt.claim.sub',v_restaurant_user::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_restaurant_user,'role','authenticated')::text,true);
  v_result:=public.marsoul_restaurant_dispatch_job(v_food_job);
  -- Customer approval already dispatched the first wave. A restaurant retry must
  -- be idempotent: report the existing live wave instead of duplicating offers.
  if v_result->>'status' not in ('offers_sent','dispatching')
     or coalesce((v_result->>'live_offers')::integer,coalesce((v_result->>'offers_sent')::integer,0))<1 then
    raise exception 'Approved food order must retain its existing live dispatch wave: %',v_result;
  end if;
  perform public.marsoul_restaurant_dispatch_job(v_food_job);
  select count(*) into v_rows from public.marsoul_delivery_assignments
  where job_id=v_food_job and courier_user_id=v_courier and status='offered';
  if v_rows<>1 then raise exception 'Repeated restaurant dispatch created duplicate courier offers'; end if;

  -- For food orders, restaurant acceptance alone cannot change the customer's approved price.
  select id into v_food_assignment from public.marsoul_delivery_assignments
  where job_id=v_food_job and courier_user_id=v_courier and status='offered';
  if v_food_assignment is null then raise exception 'Approved food-order courier offer is missing'; end if;
  perform set_config('request.jwt.claim.sub',v_courier::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_courier,'role','authenticated')::text,true);
  v_result:=public.marsoul_courier_propose_price(v_food_assignment,25,'المسافة والانتظار عند الاستلام');
  if v_result->>'status'<>'price_change_requested' then raise exception 'Food courier price proposal failed: %',v_result; end if;

  perform set_config('request.jwt.claim.sub',v_restaurant_user::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_restaurant_user,'role','authenticated')::text,true);
  v_result:=public.marsoul_restaurant_review_price(v_food_assignment,true);
  if v_result->>'status'<>'awaiting_customer_approval'
     or v_result->>'customer_approval_required'<>'true' then
    raise exception 'Food courier price increase must wait for customer approval: %',v_result;
  end if;
  if (select status from public.marsoul_delivery_assignments where id=v_food_assignment)<>'price_change_requested' then
    raise exception 'Food courier moved before customer approved the increase';
  end if;

  perform set_config('request.jwt.claim.sub',v_customer::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_customer,'role','authenticated')::text,true);
  select courier_price_reason,courier_proposed_fee_egp
    into v_customer_reason,v_customer_fee
  from public.marsoul_customer_list_pending_fees() where job_id=v_food_job;
  if not found or v_customer_reason<>'المسافة والانتظار عند الاستلام' or v_customer_fee<>25 then
    raise exception 'Food customer cannot see courier increase reason and proposed fee';
  end if;
  v_result:=public.marsoul_customer_approve_fee(v_food_job,25);
  if v_result->>'status'<>'assigned'
     or (select status from public.marsoul_delivery_assignments where id=v_food_assignment)<>'accepted' then
    raise exception 'Food courier was not released after customer approved the increase: %',v_result;
  end if;

  -- Generic public delivery fixture is created under the restaurant owner's authorized
  -- subscription context; the customer remains the request creator.
  perform set_config('request.jwt.claim.sub',v_restaurant_user::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_restaurant_user,'role','authenticated')::text,true);
  insert into public.service_requests(id,organization_id,created_by,request_type,title,details,city,status,is_public)
  values(v_delivery_request,v_org,v_customer,'delivery','طلب توصيل عام للاختبار','اختبار التوزيع الجغرافي التلقائي','العبور','open',true);
  insert into public.delivery_route_details(
    delivery_request_id,created_by,trip_type,pickup_address,pickup_latitude,pickup_longitude,
    dropoff_address,dropoff_latitude,dropoff_longitude,road_distance_meters,road_duration_seconds,dropoff_city
  ) values(
    v_delivery_request,v_customer,'in_city','موقع الاستلام العام',30.149,31.469,
    'موقع التسليم العام',30.151,31.471,1800,420,'العبور'
  );
  select pricing_rule_id into v_pricing_rule from public.marsoul_jobs where id=v_job;
  insert into public.marsoul_jobs(
    source_request_id,trip_type,road_distance_km,pricing_rule_id,delivery_fee_egp,
    customer_user_id,route_change_delta_fee_egp,quote_valid,pickup_city,pickup_address,
    pickup_latitude,pickup_longitude,dropoff_city,dropoff_address,dropoff_latitude,
    dropoff_longitude,created_by,status
  ) values(
    v_delivery_request,'intra_city',1.8,v_pricing_rule,10,v_customer,10,true,
    'العبور','موقع الاستلام العام',30.149,31.469,'العبور','موقع التسليم العام',
    30.151,31.471,v_customer,'awaiting_customer_approval'
  ) returning id into v_generic_job;

  perform set_config('request.jwt.claim.sub',v_customer::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_customer,'role','authenticated')::text,true);
  v_result:=public.marsoul_customer_approve_fee(v_generic_job,10);
  if v_result->>'status'<>'dispatching' or (v_result->>'offers_created')::integer<1 then
    raise exception 'Customer approval did not automatically dispatch the generic Marsoul job: %',v_result;
  end if;
  select count(*) into v_rows from public.marsoul_delivery_assignments
  where job_id=v_generic_job
    and courier_user_id in (v_courier,v_courier2,v_courier3,v_courier4)
    and status='offered' and expires_at>now()
    and pickup_distance_km is not null and pickup_eta_minutes is not null
    and pickup_eta_minutes>=1;
  if v_rows<>3 then
    raise exception 'Automatic geo dispatch must create three offers for the nearest eligible couriers with distance and ETA; got %',v_rows;
  end if;

  -- Retry regression: first wave is limited to three couriers; after their 45-second
  -- offers expire, the scheduler must advance to the fourth courier, never recycle the first three.
  perform set_config('request.jwt.claim.sub',v_restaurant_user::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_restaurant_user,'role','authenticated')::text,true);
  v_result:=public.marsoul_restaurant_create_job(
    v_org,'restaurant_standalone',null,'شحنة اختبار إعادة التوزيع',
    'العبور','الحي الأول','عنوان استلام إعادة التوزيع',30.149,31.469,
    'العبور','الحي الثاني','عنوان تسليم إعادة التوزيع',30.151,31.471,
    'مستلم إعادة التوزيع','01000000008',v_tariff,now()
  );
  v_retry_job:=(v_result->>'job_id')::uuid;
  v_result:=public.marsoul_restaurant_dispatch_job(v_retry_job);
  if coalesce((v_result->>'offers_sent')::integer,0)<>3 then
    raise exception 'Initial dispatch wave must offer at most three couriers: %',v_result;
  end if;
  update public.marsoul_delivery_assignments
    set expires_at=now()-interval '1 second'
  where job_id=v_retry_job and status='offered';
  v_retry_result:=private.marsoul_restaurant_dispatch_retry_tick();
  if (v_retry_result->>'processed_jobs')::integer<1 then
    raise exception 'Scheduler did not process the expired restaurant dispatch: %',v_retry_result;
  end if;
  select count(*),count(distinct courier_user_id)
    into v_rows,v_retry_count
  from public.marsoul_delivery_assignments where job_id=v_retry_job;
  if v_rows<>4 or v_retry_count<>4 then
    raise exception 'Retry must advance to the fourth unique courier without recycling expired offers; rows %, unique %',v_rows,v_retry_count;
  end if;
  select count(*) into v_rows from public.marsoul_delivery_assignments
    where job_id=v_retry_job and status='offered' and expires_at>now();
  if v_rows<>1 then raise exception 'Retry must create exactly one live offer for the next courier; got %',v_rows; end if;

end;
$test$;
rollback;
