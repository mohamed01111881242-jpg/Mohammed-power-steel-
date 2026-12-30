-- Restaurant-initiated Marsoul dispatch, live GPS estimate, and courier price negotiation.
-- Runs only against the disposable CI Supabase database. All fixtures are rolled back.
begin;
do $test$
declare
  v_restaurant_user uuid:=gen_random_uuid();
  v_courier uuid:=gen_random_uuid();
  v_outsider uuid:=gen_random_uuid();
  v_org uuid:=gen_random_uuid();
  v_tariff uuid:=gen_random_uuid();
  v_job uuid;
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
    (v_courier,'authenticated','authenticated','marsoul-dispatch-courier-'||v_courier||'@example.test',
     extensions.crypt('test-password',extensions.gen_salt('bf')),now(),
     '{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Dispatch Courier"}'::jsonb,now(),now()),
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
  values(v_courier,true,30.15,31.47,'العبور','granted',now());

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
  if v_result->>'status'<>'offers_sent' or (v_result->>'offers_sent')::integer<>1 then
    raise exception 'Nearest courier offer was not sent: %',v_result;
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
  if v_result->>'status'<>'awaiting_customer_approval'
     or (v_result->>'fee_egp')::numeric<>25
     or v_result->>'customer_approval_required'<>'true' then
    raise exception 'Restaurant approval must request a new customer approval: %',v_result;
  end if;
  if (select status from public.marsoul_delivery_assignments where id=v_assignment)<>'price_change_requested'
     or (select customer_approved_fee_egp from public.marsoul_jobs where id=v_job) is not null
     or (select status from public.marsoul_jobs where id=v_job)<>'awaiting_customer_approval' then
    raise exception 'Restaurant acceptance incorrectly bypassed customer approval';
  end if;
  select courier_price_reason,courier_proposed_fee_egp into v_customer_reason,v_customer_fee
  from public.marsoul_customer_list_pending_fees() where job_id=v_job;
  if v_customer_reason<>'المسافة والانتظار عند الاستلام' or v_customer_fee<>25 then
    raise exception 'Customer approval screen does not disclose courier price reason and proposed fee';
  end if;
  -- The standalone restaurant is the customer of this delivery and must explicitly accept the new fee.
  v_result:=public.marsoul_customer_approve_fee(v_job,25);
  if v_result->>'status'<>'assigned' or (v_result->>'approved_fee_egp')::numeric<>25 then
    raise exception 'Customer approval did not release the courier assignment: %',v_result;
  end if;
  if (select status from public.marsoul_delivery_assignments where id=v_assignment)<>'accepted'
     or (select customer_approved_fee_egp from public.marsoul_jobs where id=v_job)<>25 then
    raise exception 'Courier was not accepted after explicit customer approval';
  end if;

  perform set_config('request.jwt.claim.sub',v_restaurant_user::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_restaurant_user,'role','authenticated')::text,true);
  v_result:=public.marsoul_customer_issue_delivery_code(v_job);
  v_code:=v_result->>'delivery_code';
  if length(coalesce(v_code,''))<>6 then raise exception 'Restaurant could not issue recipient handoff code'; end if;

  perform set_config('request.jwt.claim.sub',v_courier::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_courier,'role','authenticated')::text,true);
  perform public.marsoul_update_job_status(v_assignment,'heading_to_pickup');
  perform public.marsoul_update_job_status(v_assignment,'picked_up');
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
end;
$test$;
rollback;
