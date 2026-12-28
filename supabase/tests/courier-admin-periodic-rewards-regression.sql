-- Group-scoped periodic rewards: eligibility, idempotency, wallet credit, and admin-only access.
begin;
do $$
declare
  v_admin uuid:=gen_random_uuid();
  v_company_courier uuid:=gen_random_uuid();
  v_platform_courier uuid:=gen_random_uuid();
  v_supervisor uuid:=gen_random_uuid();
  v_org uuid:=gen_random_uuid();
  v_company_group uuid:=gen_random_uuid();
  v_platform_group uuid:=gen_random_uuid();
  v_company_start uuid:=gen_random_uuid();
  v_platform_start uuid:=gen_random_uuid();
  v_company_request uuid:=gen_random_uuid();
  v_platform_request uuid:=gen_random_uuid();
  v_company_campaign uuid;
  v_platform_campaign uuid;
  v_company_award uuid;
  v_platform_award uuid;
  v_count integer;
begin
  insert into auth.users(id,raw_user_meta_data) values
    (v_admin,'{"display_name":"مدير المكافآت"}'),
    (v_company_courier,'{"display_name":"مندوب شركة"}'),
    (v_platform_courier,'{"display_name":"مندوب معارف"}'),
    (v_supervisor,'{"display_name":"مشرف المجموعة"}');
  perform set_config('test.platform_admin_id',v_admin::text,true);
  perform set_config('request.jwt.claim.sub',v_admin::text,true);

  insert into public.organizations(id,name,account_type,created_by)
  values(v_org,'شركة اختبار المكافآت','delivery_company',v_admin);
  insert into public.memberships(organization_id,user_id,member_role)
  values(v_org,v_company_courier,'staff');
  insert into public.platform_courier_profiles(user_id,display_name,approval_status)
  values(v_platform_courier,'مندوب معارف','approved');

  insert into public.courier_zone_groups(id,name,courier_source,organization_id,created_by,is_active)
  values
    (v_company_group,'مجموعة شركة المكافآت','company',v_org,v_admin,true),
    (v_platform_group,'مجموعة معارف للمكافآت','platform',null,v_admin,true);
  insert into public.courier_zone_group_members(group_id,user_id)
  values(v_company_group,v_company_courier),(v_platform_group,v_platform_courier);
  update public.courier_zone_groups set supervisor_user_id=v_supervisor where id=v_company_group;

  insert into public.courier_start_assignments(
    id,user_id,courier_source,organization_id,place_label,latitude,longitude,
    radius_m,start_time,active_from,active_until,is_active,created_by
  ) values
    (v_company_start,v_company_courier,'company',v_org,'نقطة الشركة',30,31,100,'09:00',current_date-7,current_date,true,v_admin),
    (v_platform_start,v_platform_courier,'platform',null,'نقطة معارف',30,31,100,'09:00',current_date-7,current_date,true,v_admin);
  insert into public.courier_start_attendance(
    assignment_id,user_id,work_date,checked_in_at,latitude,longitude,distance_m,status
  ) values
    (v_company_start,v_company_courier,current_date-2,now(),30,31,5,'present'),
    (v_platform_start,v_platform_courier,current_date-2,now(),30,31,5,'present');

  insert into public.service_requests(id,organization_id,created_by,request_type,title,details,city)
  values
    (v_company_request,v_org,v_admin,'delivery','طلب شركة للاختبار','اختبار مكافأة الشركة','القاهرة'),
    (v_platform_request,v_org,v_admin,'delivery','طلب معارف للاختبار','اختبار مكافأة معارف','القاهرة');
  insert into public.delivery_courier_assignments(
    delivery_request_id,provider_organization_id,courier_user_id,assigned_by,status,offered_at,responded_at,picked_up_at,delivered_at
  ) values(v_company_request,v_org,v_company_courier,v_admin,'delivered',
    now()-interval '3 days',now()-interval '3 days'+interval '20 seconds',
    now()-interval '3 days'+interval '60 seconds',now()-interval '3 days'+interval '600 seconds');
  insert into public.platform_delivery_assignments(
    delivery_request_id,courier_user_id,status,offered_at,responded_at,picked_up_at,delivered_at
  ) values(v_platform_request,v_platform_courier,'delivered',
    now()-interval '3 days',now()-interval '3 days'+interval '20 seconds',
    now()-interval '3 days'+interval '60 seconds',now()-interval '3 days'+interval '600 seconds');

  v_company_campaign:=public.admin_create_courier_reward_campaign(
    v_company_group,'مكافأة أسبوعية للشركة','اختبار','weekly',
    now()-interval '7 days',now()-interval '1 day',1,1,null
  );
  v_platform_campaign:=public.admin_create_courier_reward_campaign(
    v_platform_group,'مكافأة شهرية لمعـارف','اختبار','monthly',
    now()-interval '30 days',now()-interval '1 day',1,1,null
  );

  -- Test fixture injects admin-configured rules after creation; live RPC requires future campaigns.
  update public.courier_admin_reward_campaigns set tier_rules=jsonb_build_object(
    'weights',jsonb_build_object('response',35,'delivery',35,'volume',30),
    'thresholds',jsonb_build_array(
      jsonb_build_object('tier','first','min_score',90,'reward_egp',100),
      jsonb_build_object('tier','second','min_score',80,'reward_egp',70),
      jsonb_build_object('tier','third','min_score',70,'reward_egp',40),
      jsonb_build_object('tier','fourth','min_score',0,'reward_egp',20)),
    'max_response_seconds',60,'max_delivery_seconds',1200,'volume_target_deliveries',2
  ) where id in (v_company_campaign,v_platform_campaign);
  select public.admin_generate_courier_reward_awards(v_company_campaign) into v_count;
  if v_count<>1 then raise exception 'Expected one eligible company award, got %',v_count; end if;
  select public.admin_generate_courier_reward_awards(v_platform_campaign) into v_count;
  if v_count<>1 then raise exception 'Expected one eligible platform award, got %',v_count; end if;
  if (select count(*) from public.maaref_notifications
      where user_id=v_supervisor
        and event_key='courier_reward_results_ready:'||v_company_campaign::text||':'||v_supervisor::text)<>1 then
    raise exception 'Assigned supervisor must receive one deduplicated reward-results notification';
  end if;
  select public.admin_generate_courier_reward_awards(v_company_campaign) into v_count;
  if v_count<>0 then raise exception 'Award generation must be idempotent'; end if;

  select id into v_company_award from public.courier_admin_reward_awards where campaign_id=v_company_campaign;
  select id into v_platform_award from public.courier_admin_reward_awards where campaign_id=v_platform_campaign;
  if v_company_award is null or v_platform_award is null then raise exception 'Expected both award rows'; end if;
  if not exists(select 1 from public.courier_admin_reward_awards
    where id=v_company_award and tier='fourth' and score>=57 and score<58
      and average_response_seconds=20 and average_delivery_seconds=540
      and scoring_snapshot->>'volume_score'='50.00') then
    raise exception 'Volume score must use the admin target (1 of 2 deliveries = 50 points), alongside response and delivery speed';
  end if;

  perform public.admin_review_courier_reward_award(v_company_award,'approve');
  perform public.admin_review_courier_reward_award(v_platform_award,'approve');
  if not exists(select 1 from public.courier_wallet_ledger
    where organization_id=v_org and courier_user_id=v_company_courier
      and idempotency_key='admin-reward:'||v_company_award::text and amount_egp=20 and status='posted') then
    raise exception 'Company reward was not credited to the company courier wallet';
  end if;
  if not exists(select 1 from public.platform_courier_wallet_ledger
    where courier_user_id=v_platform_courier and reward_award_id=v_platform_award
      and amount_egp=20 and status='approved') then
    raise exception 'Platform reward was not credited to the platform courier wallet';
  end if;

  update public.courier_zone_groups set supervisor_user_id=v_supervisor where id=v_company_group;

  -- Admin historical report returns the campaign/courier result within the requested dates.
  perform set_config('request.jwt.claim.sub',v_admin::text,true);
  if (select count(*) from public.admin_get_courier_reward_trends(
      v_company_group,current_date-10,current_date))<>1 then
    raise exception 'Admin historical reward trend report must include the evaluated courier result';
  end if;
  if not exists(select 1 from public.admin_get_courier_reward_trends(
      v_company_group,current_date-10,current_date)
      where courier_user_id=v_company_courier and rank_position=1
        and completed_deliveries=1 and attendance_days=1 and tier='fourth') then
    raise exception 'Historical reward report must preserve courier score and operational metrics';
  end if;
  begin
    perform * from public.admin_get_courier_reward_trends(v_company_group,current_date,current_date-1);
    raise exception 'Historical report must reject an inverted date range';
  exception when invalid_parameter_value then null;
  end;

  perform set_config('request.jwt.claim.sub',v_company_courier::text,true);
  if (select count(*) from public.get_my_courier_admin_rewards(v_org))<>1 then
    raise exception 'Company courier must see their own approved reward';
  end if;
  if not exists(
    select 1 from public.get_courier_reward_group_leaderboard(v_company_campaign)
    where is_current_user and rank_position=1 and group_total_count=1
      and courier_name='مندوب شركة'
  ) then
    raise exception 'Courier must see own rank and group total without other courier identities';
  end if;
  begin
    perform * from public.get_courier_reward_group_leaderboard(v_platform_campaign);
    raise exception 'Courier must not read another group leaderboard';
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claim.sub',v_supervisor::text,true);
  if (select count(*) from public.get_courier_reward_group_leaderboard(v_company_campaign))<>1 then
    raise exception 'Assigned supervisor must read the full leaderboard for their assigned group';
  end if;
  begin
    perform * from public.get_courier_reward_group_leaderboard(v_platform_campaign);
    raise exception 'Supervisor must not read a group outside their assignment';
  exception when insufficient_privilege then null;
  end;
  begin
    perform * from public.admin_list_courier_reward_campaigns();
    raise exception 'Non-admin must not list platform reward campaigns';
  exception when insufficient_privilege then null;
  end;
end $$;
rollback;
