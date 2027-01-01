-- Snapshot live public RPC definitions referenced by Maaref front-end pages.
-- These definitions existed in the deployed database but were not represented in tracked migrations.
-- Keep fresh project provisioning and the live project aligned; grants are restored from deployed ACLs.

CREATE OR REPLACE FUNCTION public.admin_check_platform_permission(p_permission text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select case when auth.uid() is null then false when private.is_platform_admin() then true
 else exists(select 1 from public.platform_admin_staff s where s.user_id=auth.uid() and s.is_active and p_permission=any(s.permissions)) end;
$function$;

REVOKE ALL ON FUNCTION public.admin_check_platform_permission(text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_check_platform_permission(text) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.admin_check_platform_permission(text) TO "service_role";

CREATE OR REPLACE FUNCTION public.admin_list_platform_courier_leaves()
 RETURNS TABLE(id uuid, courier_user_id uuid, display_name text, request_type text, starts_at timestamp with time zone, ends_at timestamp with time zone, reason text, status text, created_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not public.admin_check_platform_permission('couriers.read') then raise exception 'Platform admin access required' using errcode='42501'; end if;
 return query select l.id,l.courier_user_id,p.display_name,l.request_type,l.starts_at,l.ends_at,l.reason,l.status,l.created_at
 from public.platform_courier_leave_requests l join public.platform_courier_profiles p on p.user_id=l.courier_user_id
 order by case when l.status='pending' then 0 else 1 end,l.created_at desc limit 100;
end;
$function$;

REVOKE ALL ON FUNCTION public.admin_list_platform_courier_leaves() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_list_platform_courier_leaves() TO "authenticated";
GRANT EXECUTE ON FUNCTION public.admin_list_platform_courier_leaves() TO "service_role";

CREATE OR REPLACE FUNCTION public.admin_list_platform_courier_payouts()
 RETURNS TABLE(id uuid, courier_user_id uuid, display_name text, phone text, amount_egp numeric, note text, status text, created_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not public.admin_check_platform_permission('finance.read') then raise exception 'Platform admin access required' using errcode='42501'; end if;
 return query select p.id,p.courier_user_id,c.display_name,c.phone,p.amount_egp,p.note,p.status,p.created_at
 from public.platform_courier_payout_requests p join public.platform_courier_profiles c on c.user_id=p.courier_user_id
 order by case p.status when 'pending' then 0 when 'approved' then 1 else 2 end,p.created_at desc limit 100;
end;
$function$;

REVOKE ALL ON FUNCTION public.admin_list_platform_courier_payouts() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_list_platform_courier_payouts() TO "authenticated";
GRANT EXECUTE ON FUNCTION public.admin_list_platform_courier_payouts() TO "service_role";

CREATE OR REPLACE FUNCTION public.admin_list_platform_couriers()
 RETURNS TABLE(user_id uuid, display_name text, phone text, vehicle_type text, service_areas text[], approval_status text, is_available boolean, current_city text, last_seen_at timestamp with time zone, current_latitude double precision, current_longitude double precision, active_tasks bigint, created_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not public.admin_check_platform_permission('couriers.read') then raise exception 'Platform admin access required' using errcode='42501'; end if;
 return query
 select p.user_id,p.display_name,p.phone,p.vehicle_type,p.service_areas,p.approval_status,
  coalesce(pr.is_available,false),pr.current_city,pr.last_seen_at,pr.current_latitude,pr.current_longitude,
  (select count(*) from public.platform_delivery_assignments a where a.courier_user_id=p.user_id
   and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer')),
  p.created_at
 from public.platform_courier_profiles p
 left join public.platform_courier_presence pr on pr.user_id=p.user_id
 order by case p.approval_status when 'pending' then 0 when 'approved' then 1 else 2 end,p.created_at desc;
end;
$function$;

REVOKE ALL ON FUNCTION public.admin_list_platform_couriers() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_list_platform_couriers() TO "authenticated";
GRANT EXECUTE ON FUNCTION public.admin_list_platform_couriers() TO "service_role";

CREATE OR REPLACE FUNCTION public.admin_list_platform_delivery_assignments()
 RETURNS TABLE(assignment_id uuid, delivery_request_id uuid, request_title text, request_city text, courier_user_id uuid, courier_name text, status text, offered_at timestamp with time zone, attempt_expires_at timestamp with time zone, attempt_number integer, delivery_priority text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not public.admin_check_platform_permission('delivery.read') then raise exception 'Platform admin access required' using errcode='42501'; end if;
 return query
 select a.id,a.delivery_request_id,r.title,r.city,a.courier_user_id,p.display_name,a.status,a.offered_at,
  d.expires_at,d.attempt_number,r.delivery_priority
 from public.platform_delivery_assignments a
 join public.service_requests r on r.id=a.delivery_request_id
 join public.platform_courier_profiles p on p.user_id=a.courier_user_id
 left join lateral (select x.expires_at,x.attempt_number from public.platform_delivery_dispatch_attempts x
  where x.assignment_id=a.id order by x.attempt_number desc limit 1) d on true
 order by a.updated_at desc limit 100;
end;
$function$;

REVOKE ALL ON FUNCTION public.admin_list_platform_delivery_assignments() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_list_platform_delivery_assignments() TO "authenticated";
GRANT EXECUTE ON FUNCTION public.admin_list_platform_delivery_assignments() TO "service_role";

CREATE OR REPLACE FUNCTION public.admin_list_temp_courier_bookings()
 RETURNS TABLE(booking_id uuid, title text, city text, area text, status text, starts_at timestamp with time zone, ends_at timestamp with time zone, requester_kind text, requester_user_id uuid, selected_courier_user_id uuid, accepted_amount_egp numeric, applications_count bigint, open_incidents bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if auth.uid() is null or lower(coalesce(auth.jwt()->>'email',''))<>'mohamed01111881242@gmail.com' then raise exception 'غير مصرح: إدارة المنصة فقط'; end if;
 return query select b.id,b.title,b.city,b.area,b.status,b.starts_at,b.ends_at,b.requester_kind,b.requester_user_id,b.selected_courier_user_id,b.accepted_amount_egp,
  (select count(*) from public.maaref_temp_courier_applications a where a.booking_id=b.id),
  (select count(*) from public.maaref_temp_courier_incidents i where i.booking_id=b.id and i.status in ('open','under_review'))
 from public.maaref_temp_courier_bookings b order by b.created_at desc limit 500;
end $function$;

REVOKE ALL ON FUNCTION public.admin_list_temp_courier_bookings() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_list_temp_courier_bookings() TO "authenticated";
GRANT EXECUTE ON FUNCTION public.admin_list_temp_courier_bookings() TO "service_role";

CREATE OR REPLACE FUNCTION public.admin_list_temp_courier_incidents()
 RETURNS TABLE(incident_id uuid, booking_id uuid, title text, city text, area text, reported_by uuid, incident_type text, description text, incident_status text, booking_status text, created_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'auth', 'pg_temp'
AS $function$
begin
 if auth.uid() is null or lower(coalesce(auth.jwt()->>'email',''))<>'mohamed01111881242@gmail.com' then raise exception 'غير مصرح: إدارة المنصة فقط'; end if;
 return query select i.id,i.booking_id,b.title,b.city,b.area,i.reported_by,i.incident_type,i.description,i.status,b.status,i.created_at
 from public.maaref_temp_courier_incidents i join public.maaref_temp_courier_bookings b on b.id=i.booking_id
 where i.status in ('open','under_review') order by i.created_at asc limit 300;
end $function$;

REVOKE ALL ON FUNCTION public.admin_list_temp_courier_incidents() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_list_temp_courier_incidents() TO "authenticated";
GRANT EXECUTE ON FUNCTION public.admin_list_temp_courier_incidents() TO "service_role";

CREATE OR REPLACE FUNCTION public.admin_manage_organizations(p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_actor uuid := auth.uid();
  v_org_id uuid;
  v_user_id uuid;
  v_membership_id uuid;
  v_plan_id uuid;
  v_plan_days integer;
  v_result jsonb;
  v_email text;
  v_role text;
begin
  if v_actor is null or not private.is_platform_admin() then
    raise exception 'Platform owner access required' using errcode = '42501';
  end if;

  if p_action = 'list' then
    select jsonb_build_object(
      'organizations', coalesce((
        select jsonb_agg(
          jsonb_build_object(
            'id',o.id,'name',o.name,'account_type',o.account_type,
            'description',o.description,'city',o.city,'phone',o.phone,
            'whatsapp_phone',o.whatsapp_phone,'specialties',o.specialties,
            'service_areas',o.service_areas,'website_url',o.website_url,
            'is_listed',o.is_listed,'is_verified',o.is_verified,
            'created_by',o.created_by,'created_at',o.created_at,
            'subscription',(
              select jsonb_build_object(
                'id',s.id,'status',s.status,'plan_id',s.plan_id,
                'plan_code',pl.code,'plan_name',pl.name,
                'current_period_start',s.current_period_start,
                'current_period_end',s.current_period_end,
                'trial_started_at',s.trial_started_at,'trial_ends_at',s.trial_ends_at,
                'grace_until',s.grace_until,'auto_renew',s.auto_renew
              )
              from public.subscriptions s
              join public.subscription_plans pl on pl.id=s.plan_id
              where s.organization_id=o.id
            ),
            'members',coalesce((
              select jsonb_agg(jsonb_build_object(
                'id',m.id,'user_id',m.user_id,'email',u.email,
                'full_name',pr.full_name,'member_role',m.member_role
              ) order by m.created_at)
              from public.memberships m
              left join auth.users u on u.id=m.user_id
              left join public.profiles pr on pr.id=m.user_id
              where m.organization_id=o.id
            ),'[]'::jsonb)
          ) order by o.created_at desc
        )
        from public.organizations o
      ),'[]'::jsonb),
      'plans',coalesce((
        select jsonb_agg(jsonb_build_object(
          'id',id,'code',code,'name',name,'price_egp',price_egp,
          'billing_period_days',billing_period_days,'is_free',is_free,
          'is_active',is_active,'features',features
        ) order by display_order,name)
        from public.subscription_plans
        where is_active=true
      ),'[]'::jsonb)
    ) into v_result;
    return v_result;

  elsif p_action = 'update_org' then
    v_org_id := nullif(p_payload->>'organization_id','')::uuid;
    update public.organizations set
      name=coalesce(nullif(p_payload->>'name',''),name),
      account_type=coalesce(nullif(p_payload->>'account_type',''),account_type),
      description=case when p_payload ? 'description' then p_payload->>'description' else description end,
      city=case when p_payload ? 'city' then p_payload->>'city' else city end,
      phone=case when p_payload ? 'phone' then p_payload->>'phone' else phone end,
      whatsapp_phone=case when p_payload ? 'whatsapp_phone' then p_payload->>'whatsapp_phone' else whatsapp_phone end,
      website_url=case when p_payload ? 'website_url' then nullif(p_payload->>'website_url','') else website_url end,
      specialties=case when p_payload ? 'specialties' then coalesce(array(select jsonb_array_elements_text(p_payload->'specialties')),'{}'::text[]) else specialties end,
      service_areas=case when p_payload ? 'service_areas' then coalesce(array(select jsonb_array_elements_text(p_payload->'service_areas')),'{}'::text[]) else service_areas end,
      is_listed=case when p_payload ? 'is_listed' then (p_payload->>'is_listed')::boolean else is_listed end,
      is_verified=case when p_payload ? 'is_verified' then (p_payload->>'is_verified')::boolean else is_verified end,
      updated_at=now()
    where id=v_org_id;
    if not found then raise exception 'Organization not found'; end if;
    insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
    values(v_actor,'update_organization','organization',v_org_id,p_payload-'organization_id');
    return jsonb_build_object('success',true,'organization_id',v_org_id);

  elsif p_action = 'set_plan' then
    v_org_id := nullif(p_payload->>'organization_id','')::uuid;
    v_plan_id := nullif(p_payload->>'plan_id','')::uuid;
    select billing_period_days into v_plan_days from public.subscription_plans where id=v_plan_id and is_active=true;
    if v_plan_days is null then raise exception 'Active plan not found'; end if;
    if not exists(select 1 from public.organizations where id=v_org_id) then raise exception 'Organization not found'; end if;
    v_plan_days := greatest(1,least(coalesce(nullif(p_payload->>'period_days','')::integer,v_plan_days),3650));
    insert into public.subscriptions(
      organization_id,plan_id,status,started_at,current_period_start,current_period_end,
      grace_until,trial_started_at,trial_ends_at,auto_renew,updated_at
    ) values(
      v_org_id,v_plan_id,'active',now(),now(),now()+make_interval(days=>v_plan_days),
      now()+make_interval(days=>v_plan_days+7),null,null,false,now()
    )
    on conflict(organization_id) do update set
      plan_id=excluded.plan_id,status='active',started_at=now(),
      current_period_start=now(),current_period_end=excluded.current_period_end,
      grace_until=excluded.grace_until,trial_started_at=null,trial_ends_at=null,
      canceled_at=null,cancellation_reason=null,auto_renew=false,updated_at=now();
    insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
    values(v_actor,'activate_plan','organization',v_org_id,p_payload-'organization_id');
    return jsonb_build_object('success',true,'organization_id',v_org_id,'period_days',v_plan_days);

  elsif p_action = 'cancel_plan' then
    v_org_id := nullif(p_payload->>'organization_id','')::uuid;
    delete from public.subscriptions where organization_id=v_org_id;
    insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
    values(v_actor,'cancel_plan_return_to_free','organization',v_org_id,jsonb_build_object('reason',coalesce(p_payload->>'reason','Admin action')));
    return jsonb_build_object('success',true,'organization_id',v_org_id,'status','free');

  elsif p_action = 'add_member' then
    v_org_id := nullif(p_payload->>'organization_id','')::uuid;
    v_email := lower(trim(coalesce(p_payload->>'email','')));
    v_role := coalesce(nullif(p_payload->>'member_role',''),'staff');
    if v_role not in ('owner','admin','manager','staff') then raise exception 'Invalid member role'; end if;
    select id into v_user_id from auth.users where lower(email)=v_email limit 1;
    if v_user_id is null then raise exception 'No registered account found for this email. The person must register first.'; end if;
    if not exists(select 1 from public.organizations where id=v_org_id) then raise exception 'Organization not found'; end if;
    select id into v_membership_id from public.memberships where organization_id=v_org_id and user_id=v_user_id;
    if v_membership_id is null then
      insert into public.memberships(organization_id,user_id,member_role) values(v_org_id,v_user_id,v_role);
    else
      update public.memberships set member_role=v_role where id=v_membership_id;
    end if;
    insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
    values(v_actor,'add_or_update_member','organization',v_org_id,jsonb_build_object('email',v_email,'member_role',v_role));
    return jsonb_build_object('success',true,'organization_id',v_org_id,'user_id',v_user_id);

  elsif p_action = 'remove_member' then
    v_membership_id := nullif(p_payload->>'membership_id','')::uuid;
    delete from public.memberships where id=v_membership_id and member_role <> 'owner';
    if not found then raise exception 'Member not found or is the organization owner'; end if;
    insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
    values(v_actor,'remove_member','membership',v_membership_id,'{}'::jsonb);
    return jsonb_build_object('success',true,'membership_id',v_membership_id);

  elsif p_action = 'set_member_role' then
    v_membership_id := nullif(p_payload->>'membership_id','')::uuid;
    v_role := coalesce(p_payload->>'member_role','staff');
    if v_role not in ('owner','admin','manager','staff') then raise exception 'Invalid member role'; end if;
    update public.memberships set member_role=v_role where id=v_membership_id;
    if not found then raise exception 'Member not found'; end if;
    insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
    values(v_actor,'change_member_role','membership',v_membership_id,jsonb_build_object('member_role',v_role));
    return jsonb_build_object('success',true,'membership_id',v_membership_id,'member_role',v_role);
  end if;

  raise exception 'Unsupported admin action';
end;
$function$;

REVOKE ALL ON FUNCTION public.admin_manage_organizations(text,jsonb) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_manage_organizations(text,jsonb) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.admin_manage_organizations(text,jsonb) TO "service_role";

CREATE OR REPLACE FUNCTION public.admin_post_platform_courier_wallet_entry(p_user_id uuid, p_entry_type text, p_amount_egp numeric, p_description text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id uuid;
begin
 if not public.admin_check_platform_permission('finance.manage') then raise exception 'Platform admin access required' using errcode='42501'; end if;
 if p_entry_type not in ('earning','bonus','adjustment','deduction') or p_amount_egp is null or p_amount_egp<=0 then raise exception 'نوع أو مبلغ الحركة غير صحيح'; end if;
 if not exists(select 1 from public.platform_courier_profiles where user_id=p_user_id) then raise exception 'مندوب معارف غير موجود'; end if;
 insert into public.platform_courier_wallet_ledger(courier_user_id,entry_type,amount_egp,status,description)
 values(p_user_id,p_entry_type,p_amount_egp,'approved',left(coalesce(p_description,''),300)) returning id into v_id;
 perform private.queue_maaref_notification(p_user_id,'platform-courier-wallet-entry:'||v_id::text,'finance',
  'تم تحديث محفظتك','أضافت إدارة معارف حركة مالية جديدة إلى محفظتك.','courier.html',
  jsonb_build_object('entry_id',v_id,'entry_type',p_entry_type,'amount_egp',p_amount_egp));
 return v_id;
end;
$function$;

REVOKE ALL ON FUNCTION public.admin_post_platform_courier_wallet_entry(uuid,text,numeric,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_post_platform_courier_wallet_entry(uuid,text,numeric,text) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.admin_post_platform_courier_wallet_entry(uuid,text,numeric,text) TO "service_role";

CREATE OR REPLACE FUNCTION public.admin_resolve_temp_courier_incident(p_incident_id uuid, p_decision text, p_resolution_note text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth', 'pg_temp'
AS $function$
declare i public.maaref_temp_courier_incidents%rowtype;b public.maaref_temp_courier_bookings%rowtype;v_next text;
begin
 if auth.uid() is null or lower(coalesce(auth.jwt()->>'email',''))<>'mohamed01111881242@gmail.com' then raise exception 'غير مصرح: إدارة المنصة فقط'; end if;
 if p_decision not in ('resume','complete','cancel','reject') then raise exception 'قرار المراجعة غير صالح'; end if;
 select * into i from public.maaref_temp_courier_incidents where id=p_incident_id for update;
 if not found or i.status not in ('open','under_review') then raise exception 'الاعتراض غير موجود أو تمت مراجعته'; end if;
 select * into b from public.maaref_temp_courier_bookings where id=i.booking_id for update;
 if p_decision in ('resume','reject') then v_next=coalesce(nullif(i.status_before_dispute,'disputed'),b.status);
 elsif p_decision='complete' then
  if b.checked_out_at is null then raise exception 'لا يمكن إغلاق العمل كمكتمل قبل تسجيل الانصراف النهائي'; end if;
  v_next='completed';
 else v_next='cancelled'; end if;
 update public.maaref_temp_courier_incidents set status=case when p_decision='reject' then 'rejected' else 'resolved' end,
  resolution_note=left(coalesce(p_resolution_note,''),1500),resolved_by=auth.uid(),resolved_at=now() where id=p_incident_id;
 update public.maaref_temp_courier_bookings set status=v_next,updated_at=now()
 where id=i.booking_id and status in ('disputed','active','booked','completed');
 if p_decision='cancel' then
  update public.maaref_temp_courier_settlements set status='cancelled',updated_at=now() where booking_id=i.booking_id and status in ('pending','disputed');
 elsif p_decision in ('resume','reject','complete') then
  update public.maaref_temp_courier_settlements set status='pending',updated_at=now() where booking_id=i.booking_id and status='disputed';
 end if;
 insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details)
 values(i.booking_id,auth.uid(),'admin_dispute_resolved',jsonb_build_object('incident_id',i.id,'decision',p_decision,'new_booking_status',v_next));
 perform private.queue_maaref_notification(b.requester_user_id,'temp_dispute_resolved:'||i.id::text,'courier_booking','تمت مراجعة اعتراض الحجز',
  'قرار الإدارة: '||p_decision||'. '||left(coalesce(p_resolution_note,''),300),'/customer.html#temp-bookings',jsonb_build_object('booking_id',b.id,'incident_id',i.id,'decision',p_decision));
 if b.selected_courier_user_id is not null then
  perform private.queue_maaref_notification(b.selected_courier_user_id,'temp_dispute_resolved:'||i.id::text,'courier_booking','تمت مراجعة اعتراض الحجز',
   'قرار الإدارة: '||p_decision||'. '||left(coalesce(p_resolution_note,''),300),'/courier.html#temp-bookings',jsonb_build_object('booking_id',b.id,'incident_id',i.id,'decision',p_decision));
 end if;
 return jsonb_build_object('status','resolved','booking_status',v_next);
end $function$;

REVOKE ALL ON FUNCTION public.admin_resolve_temp_courier_incident(uuid,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_resolve_temp_courier_incident(uuid,text,text) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.admin_resolve_temp_courier_incident(uuid,text,text) TO "service_role";

CREATE OR REPLACE FUNCTION public.admin_review_platform_courier(p_user_id uuid, p_decision text, p_note text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not public.admin_check_platform_permission('couriers.manage') then raise exception 'Platform admin access required' using errcode='42501'; end if;
 if p_decision not in ('approved','rejected','suspended') then raise exception 'Invalid decision'; end if;
 update public.platform_courier_profiles set approval_status=p_decision,reviewed_by=(select auth.uid()),
  reviewed_at=now(),review_note=coalesce(p_note,''),updated_at=now() where user_id=p_user_id;
 if not found then raise exception 'Courier profile not found'; end if;
 if p_decision<>'approved' then
  update public.platform_courier_presence set is_available=false,updated_at=now() where user_id=p_user_id;
 end if;
 perform private.queue_maaref_notification(p_user_id,'platform-courier-review:'||p_decision||':'||p_user_id::text,
  'delivery',case p_decision when 'approved' then 'تم اعتماد حساب المندوب الحر' when 'suspended' then 'تم إيقاف حساب المندوب الحر' else 'لم تتم الموافقة على طلب المندوب الحر' end,
  case p_decision when 'approved' then 'يمكنك الآن تفعيل التوفر واستقبال مهام معارف.' when 'suspended' then 'تم إيقاف استقبال المهام مؤقتًا. راجع إدارة معارف.' else 'يمكنك مراجعة الإدارة لمعرفة سبب عدم الموافقة.' end,
  'courier.html','{}');
 return jsonb_build_object('status',p_decision);
end;
$function$;

REVOKE ALL ON FUNCTION public.admin_review_platform_courier(uuid,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_review_platform_courier(uuid,text,text) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.admin_review_platform_courier(uuid,text,text) TO "service_role";

CREATE OR REPLACE FUNCTION public.admin_review_platform_courier_leave(p_request_id uuid, p_decision text, p_reason text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid;
begin
 if not public.admin_check_platform_permission('couriers.manage') then raise exception 'Platform admin access required' using errcode='42501'; end if;
 if p_decision not in ('approved','rejected') then raise exception 'Invalid decision'; end if;
 update public.platform_courier_leave_requests set status=p_decision,reviewed_by=(select auth.uid()),reviewed_at=now(),
  review_reason=left(coalesce(p_reason,''),300)
 where id=p_request_id and status='pending' returning courier_user_id into v_user;
 if v_user is null then raise exception 'طلب الإجازة غير موجود أو تمت مراجعته'; end if;
 if p_decision='approved' and exists(select 1 from public.platform_courier_leave_requests l
   where l.courier_user_id=v_user and l.status='approved' and l.starts_at<=now() and l.ends_at>now()) then
  update public.platform_courier_presence set is_available=false,updated_at=now() where user_id=v_user;
 end if;
 perform private.queue_maaref_notification(v_user,'platform-courier-leave:'||p_request_id::text||':'||p_decision,
  'delivery',case p_decision when 'approved' then 'تمت الموافقة على طلب الإجازة / الإيقاف' else 'تم رفض طلب الإجازة / الإيقاف' end,
  case p_decision when 'approved' then 'تم اعتماد طلبك. لن تستقبل مهام خلال الفترة المعتمدة.' else 'راجع إدارة معارف لمعرفة تفاصيل القرار.' end,
  'courier.html','{}');
 return jsonb_build_object('status',p_decision);
end;
$function$;

REVOKE ALL ON FUNCTION public.admin_review_platform_courier_leave(uuid,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_review_platform_courier_leave(uuid,text,text) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.admin_review_platform_courier_leave(uuid,text,text) TO "service_role";

CREATE OR REPLACE FUNCTION public.admin_review_platform_courier_payout(p_payout_id uuid, p_decision text, p_note text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid;v_amount numeric(12,2);v_status text;
begin
 if not public.admin_check_platform_permission('finance.manage') then raise exception 'Platform admin access required' using errcode='42501'; end if;
 if p_decision not in ('approved','rejected','paid') then raise exception 'Invalid decision'; end if;
 select courier_user_id,amount_egp,status into v_user,v_amount,v_status from public.platform_courier_payout_requests where id=p_payout_id for update;
 if v_user is null then raise exception 'طلب السحب غير موجود'; end if;
 if (p_decision in ('approved','rejected') and v_status<>'pending') or (p_decision='paid' and v_status<>'approved') then
  raise exception 'حالة طلب السحب لا تسمح بهذا القرار';
 end if;
 update public.platform_courier_payout_requests set status=p_decision,reviewed_by=(select auth.uid()),reviewed_at=now(),
  review_note=left(coalesce(p_note,''),300),paid_at=case when p_decision='paid' then now() else paid_at end
 where id=p_payout_id;
 perform private.queue_maaref_notification(v_user,'platform-courier-payout-status:'||p_payout_id::text||':'||p_decision,
  'finance',case p_decision when 'approved' then 'تمت الموافقة على طلب السحب' when 'rejected' then 'تم رفض طلب السحب' else 'تم تسجيل صرف مستحقاتك' end,
  case p_decision when 'approved' then 'تم اعتماد طلب السحب، وسيتم تحديث حالته بعد الصرف.' when 'rejected' then 'راجع إدارة معارف لمعرفة سبب الرفض.' else 'تم تسجيل صرف مبلغ السحب في حسابك.' end,
  'courier.html',jsonb_build_object('payout_request_id',p_payout_id,'amount_egp',v_amount));
 return jsonb_build_object('status',p_decision,'amount_egp',v_amount);
end;
$function$;

REVOKE ALL ON FUNCTION public.admin_review_platform_courier_payout(uuid,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_review_platform_courier_payout(uuid,text,text) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.admin_review_platform_courier_payout(uuid,text,text) TO "service_role";

CREATE OR REPLACE FUNCTION public.bus_close_boarding(p_trip_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_uid uuid := (select auth.uid()); v_trip public.bus_trips;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 select * into v_trip from public.bus_trips where id=p_trip_id for update;
 if not found then raise exception 'الرحلة غير موجودة'; end if;
 if v_trip.driver_id<>v_uid and not (select private.is_platform_admin()) then raise exception 'غير مصرح بإغلاق الصعود لهذه الرحلة'; end if;
 if v_trip.status not in ('open','full') then raise exception 'الرحلة ليست نشطة'; end if;
 if v_trip.boarding_closed_at is not null then return jsonb_build_object('ok',true,'message','الصعود مغلق بالفعل'); end if;
 if exists(select 1 from public.bus_bookings where trip_id=p_trip_id and status='confirmed') then
  raise exception 'قبل التحرك: أكد صعود كل راكب أو سجّل عدم حضوره من قائمة الحجوزات';
 end if;
 update public.bus_trips set boarding_closed_at=now(),updated_at=now() where id=p_trip_id;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 select b.customer_id,'bus_boarding_closed_'||b.id::text,'delivery','الباص بدأ التحرك',
  'تم إغلاق الصعود وبدأت الرحلة. تابع موقع الباص من صفحة الحجز.','./bus.html',
  jsonb_build_object('trip_id',p_trip_id,'booking_id',b.id)
 from public.bus_bookings b where b.trip_id=p_trip_id and b.status in ('confirmed','boarded')
 on conflict do nothing;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 select w.customer_id,'bus_waitlist_closed_'||w.id::text,'delivery','تم إغلاق الصعود لهذه الرحلة',
  'السائق بدأ التحرك، ولن يتم تحويل قائمة الانتظار إلى حجز في هذه الرحلة.','./bus.html',
  jsonb_build_object('trip_id',p_trip_id,'waitlist_id',w.id)
 from public.bus_waitlist w where w.trip_id=p_trip_id and w.status='waiting'
 on conflict do nothing;
 return jsonb_build_object('ok',true,'message','تم إغلاق الصعود وإبلاغ الركاب وقائمة الانتظار');
end;
$function$;

REVOKE ALL ON FUNCTION public.bus_close_boarding(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.bus_close_boarding(uuid) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.bus_close_boarding(uuid) TO "service_role";

CREATE OR REPLACE FUNCTION public.bus_driver_wallet_summary()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
declare
 v_uid uuid:=auth.uid(); v_rate numeric(5,2); v_gross numeric(12,2); v_due numeric(12,2); v_paid numeric(12,2);
 v_trips integer; v_bookings integer; v_points integer; v_points_per_trip integer; v_silver integer; v_gold integer;
 v_level text; v_next_level text; v_next_points integer; v_progress numeric(5,2);
 v_payments jsonb; v_history jsonb;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if not exists(select 1 from public.bus_driver_profiles where user_id=v_uid) then raise exception 'لا يوجد ملف سائق لهذا الحساب'; end if;
 select platform_commission_percent into v_rate from public.bus_platform_settings where id=true;
 select points_per_completed_trip,silver_points,gold_points into v_points_per_trip,v_silver,v_gold from public.bus_driver_rewards_config where id=true;
 select coalesce(sum(b.total_fare),0),coalesce(sum(round(b.total_fare*t.platform_commission_percent/100,2)),0),count(distinct t.id),count(b.id)
 into v_gross,v_due,v_trips,v_bookings
 from public.bus_trips t join public.bus_bookings b on b.trip_id=t.id
 where t.driver_id=v_uid and t.status='completed' and b.status='boarded';
 select count(*)::integer into v_trips from public.bus_trips where driver_id=v_uid and status='completed';
 v_points:=v_trips*coalesce(v_points_per_trip,0);
 v_level:=case when v_points>=coalesce(v_gold,300) then 'ذهبي' when v_points>=coalesce(v_silver,100) then 'فضي' else 'برونزي' end;
 v_next_level:=case when v_level='برونزي' then 'فضي' when v_level='فضي' then 'ذهبي' else null end;
 v_next_points:=case when v_level='برونزي' then v_silver when v_level='فضي' then v_gold else null end;
 v_progress:=case when v_next_points is null then 100 else least(100,round(v_points::numeric/v_next_points*100,2)) end;
 select coalesce(sum(amount_egp),0) into v_paid from public.bus_driver_wallet_payments where driver_id=v_uid;
 select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'amount_egp',p.amount_egp,'payment_method',p.payment_method,'reference_note',p.reference_note,'received_at',p.received_at) order by p.received_at desc),'[]'::jsonb)
 into v_payments from (select * from public.bus_driver_wallet_payments where driver_id=v_uid order by received_at desc limit 30) p;
 select coalesce(jsonb_agg(jsonb_build_object('trip_id',x.trip_id,'route_label',x.route_label,'ended_at',x.ended_at,'bookings_count',x.bookings_count,'collected_egp',x.collected_egp,'commission_percent',x.commission_percent,'platform_due_egp',x.platform_due_egp) order by x.ended_at desc),'[]'::jsonb)
 into v_history from (
  select t.id trip_id,t.route_label,t.ended_at,count(b.id)::int bookings_count,coalesce(sum(b.total_fare),0)::numeric(12,2) collected_egp,
   t.platform_commission_percent commission_percent,coalesce(sum(round(b.total_fare*t.platform_commission_percent/100,2)),0)::numeric(12,2) platform_due_egp
  from public.bus_trips t join public.bus_bookings b on b.trip_id=t.id
  where t.driver_id=v_uid and t.status='completed' and b.status='boarded'
  group by t.id,t.route_label,t.ended_at,t.platform_commission_percent order by t.ended_at desc limit 30
 ) x;
 return jsonb_build_object('commission_percent',v_rate,'gross_collected_egp',v_gross,'platform_due_egp',v_due,'paid_to_platform_egp',v_paid,'remaining_due_egp',greatest(v_due-v_paid,0),
 'completed_trips',v_trips,'completed_bookings',v_bookings,'payments',v_payments,'history',v_history,
 'driver_points',v_points,'points_per_completed_trip',v_points_per_trip,'driver_level',v_level,'next_level',v_next_level,
 'next_level_points',v_next_points,'points_to_next_level',case when v_next_points is null then 0 else greatest(v_next_points-v_points,0) end,
 'level_progress_percent',v_progress,'silver_points',v_silver,'gold_points',v_gold);
end $function$;

REVOKE ALL ON FUNCTION public.bus_driver_wallet_summary() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.bus_driver_wallet_summary() TO "authenticated";
GRANT EXECUTE ON FUNCTION public.bus_driver_wallet_summary() TO "service_role";

CREATE OR REPLACE FUNCTION public.create_platform_courier_leave_request(p_request_type text, p_starts_at timestamp with time zone, p_ends_at timestamp with time zone, p_reason text DEFAULT ''::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=(select auth.uid());v_id uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not exists(select 1 from public.platform_courier_profiles p where p.user_id=v_user and p.approval_status='approved') then
  raise exception 'حساب المندوب غير معتمد';
 end if;
 if p_request_type not in ('planned_leave','emergency_leave','temporary_pause') or p_starts_at is null or p_ends_at<=p_starts_at then
  raise exception 'بيانات الإجازة أو الإيقاف غير صحيحة';
 end if;
 insert into public.platform_courier_leave_requests(courier_user_id,request_type,starts_at,ends_at,reason)
 values(v_user,p_request_type,p_starts_at,p_ends_at,left(coalesce(p_reason,''),300)) returning id into v_id;
 return v_id;
end;
$function$;

REVOKE ALL ON FUNCTION public.create_platform_courier_leave_request(text,timestamp with time zone,timestamp with time zone,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_platform_courier_leave_request(text,timestamp with time zone,timestamp with time zone,text) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.create_platform_courier_leave_request(text,timestamp with time zone,timestamp with time zone,text) TO "service_role";

CREATE OR REPLACE FUNCTION public.get_my_platform_courier_profile()
 RETURNS TABLE(display_name text, phone text, vehicle_type text, service_areas text[], approval_status text, is_available boolean, current_city text, last_seen_at timestamp with time zone, location_permission text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select p.display_name,p.phone,p.vehicle_type,p.service_areas,p.approval_status,
  coalesce(pr.is_available,false),pr.current_city,pr.last_seen_at,coalesce(pr.location_permission,'unknown')
 from public.platform_courier_profiles p
 left join public.platform_courier_presence pr on pr.user_id=p.user_id
 where p.user_id=(select auth.uid());
$function$;

REVOKE ALL ON FUNCTION public.get_my_platform_courier_profile() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_my_platform_courier_profile() TO "authenticated";
GRANT EXECUTE ON FUNCTION public.get_my_platform_courier_profile() TO "service_role";

CREATE OR REPLACE FUNCTION public.get_my_platform_courier_wallet_summary()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=(select auth.uid());v_credit numeric(12,2);v_debit numeric(12,2);v_pending numeric(12,2);v_reserved numeric(12,2);
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select coalesce(sum(case when entry_type in ('earning','bonus','adjustment') and status in ('approved','paid') then amount_egp else 0 end),0),
  coalesce(sum(case when entry_type='deduction' and status in ('approved','paid') then amount_egp else 0 end),0),
  coalesce(sum(case when status='pending' then amount_egp else 0 end),0)
 into v_credit,v_debit,v_pending
 from public.platform_courier_wallet_ledger where courier_user_id=v_user;
 select coalesce(sum(amount_egp),0) into v_reserved from public.platform_courier_payout_requests
 where courier_user_id=v_user and status in ('pending','approved','paid');
 return jsonb_build_object('posted_credit',v_credit,'posted_debit',v_debit,'pending_entries',v_pending,
  'reserved_payouts',v_reserved,'available_balance',greatest(0,v_credit-v_debit-v_reserved));
end;
$function$;

REVOKE ALL ON FUNCTION public.get_my_platform_courier_wallet_summary() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_my_platform_courier_wallet_summary() TO "authenticated";
GRANT EXECUTE ON FUNCTION public.get_my_platform_courier_wallet_summary() TO "service_role";

CREATE OR REPLACE FUNCTION public.get_platform_courier_route(p_delivery_request_id uuid)
 RETURNS TABLE(pickup_address text, pickup_latitude double precision, pickup_longitude double precision, dropoff_address text, dropoff_latitude double precision, dropoff_longitude double precision, destination_visible boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_status text;
begin
 select a.status into v_status from public.platform_delivery_assignments a
 where a.delivery_request_id=p_delivery_request_id and a.courier_user_id=(select auth.uid());
 if v_status is null then raise exception 'لا تملك صلاحية عرض مسار هذا الطلب' using errcode='42501'; end if;
 return query
 select coalesce(rd.pickup_address,pl.pickup_address,'نقطة الاستلام'),
  coalesce(rd.pickup_latitude,pl.pickup_latitude),coalesce(rd.pickup_longitude,pl.pickup_longitude),
  case when v_status in ('picked_up','heading_to_customer','delivered') then coalesce(rd.dropoff_address,h.dropoff_address) else null end,
  case when v_status in ('picked_up','heading_to_customer','delivered') then coalesce(rd.dropoff_latitude,h.dropoff_latitude) else null end,
  case when v_status in ('picked_up','heading_to_customer','delivered') then coalesce(rd.dropoff_longitude,h.dropoff_longitude) else null end,
  v_status in ('picked_up','heading_to_customer','delivered')
 from public.service_requests r
 left join public.delivery_route_details rd on rd.delivery_request_id=r.id
 left join public.delivery_request_pickup_locations pl on pl.delivery_request_id=r.id
 left join public.delivery_handoff_details h on h.request_id=r.id
 where r.id=p_delivery_request_id;
end;
$function$;

REVOKE ALL ON FUNCTION public.get_platform_courier_route(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_platform_courier_route(uuid) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.get_platform_courier_route(uuid) TO "service_role";

CREATE OR REPLACE FUNCTION public.list_available_delivery_companies()
 RETURNS TABLE(organization_id uuid, company_name text, description text, city text, phone text, whatsapp_phone text, service_areas text[], specialties text[], is_verified boolean, application_status text, application_id uuid, application_created_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid := (select auth.uid());
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 return query
 select o.id,o.name,o.description,o.city,o.phone,o.whatsapp_phone,o.service_areas,o.specialties,o.is_verified,
        a.status,a.id,a.created_at
 from public.organizations o
 left join lateral (
   select x.status,x.id,x.created_at from public.delivery_company_applications x
   where x.organization_id=o.id and x.courier_user_id=v_user
   order by x.created_at desc limit 1
 ) a on true
 where o.account_type='delivery_company' and o.is_listed=true
   and not exists(select 1 from public.memberships m where m.organization_id=o.id and m.user_id=v_user)
 order by o.is_verified desc,o.name;
end;
$function$;

REVOKE ALL ON FUNCTION public.list_available_delivery_companies() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.list_available_delivery_companies() TO "authenticated";
GRANT EXECUTE ON FUNCTION public.list_available_delivery_companies() TO "service_role";

CREATE OR REPLACE FUNCTION public.list_company_courier_profiles(p_organization_id uuid)
 RETURNS TABLE(courier_user_id uuid, email text, display_name text, phone text, vehicle_type text, vehicle_model text, vehicle_color text, vehicle_plate text, service_areas text[], company_notes text, company_status text, updated_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
  raise exception 'Company manager access required' using errcode='42501';
 end if;
 return query
 select m.user_id,u.email::text,coalesce(p.display_name,''),coalesce(p.phone,''),
  coalesce(p.vehicle_type,''),coalesce(p.vehicle_model,''),coalesce(p.vehicle_color,''),
  coalesce(p.vehicle_plate,''),coalesce(p.service_areas,'{}'::text[]),coalesce(p.company_notes,''),
  coalesce(p.company_status,'active'),p.updated_at
 from public.memberships m
 join auth.users u on u.id=m.user_id
 left join public.delivery_courier_profiles p on p.organization_id=m.organization_id and p.courier_user_id=m.user_id
 where m.organization_id=p_organization_id and m.member_role='staff'
 order by coalesce(nullif(p.display_name,''),u.email::text);
end;
$function$;

REVOKE ALL ON FUNCTION public.list_company_courier_profiles(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.list_company_courier_profiles(uuid) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.list_company_courier_profiles(uuid) TO "service_role";

CREATE OR REPLACE FUNCTION public.list_delivery_company_applications(p_organization_id uuid)
 RETURNS TABLE(application_id uuid, courier_user_id uuid, email text, full_name text, phone text, status text, applicant_note text, vehicle_type text, city text, experience_years numeric, service_areas text[], company_note text, created_at timestamp with time zone, updated_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if (select auth.uid()) is null or not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
  raise exception 'Delivery company manager access required' using errcode='42501';
 end if;
 if not exists(select 1 from public.organizations where id=p_organization_id and account_type='delivery_company') then
  raise exception 'Delivery company required';
 end if;
 return query
 select a.id,a.courier_user_id,u.email::text,coalesce(a.applicant_name,pr.full_name),coalesce(a.applicant_phone,pr.phone),
  a.status,a.applicant_note,a.vehicle_type,a.city,a.experience_years,a.service_areas,a.company_note,a.created_at,a.updated_at
 from public.delivery_company_applications a
 join auth.users u on u.id=a.courier_user_id
 left join public.profiles pr on pr.id=a.courier_user_id
 where a.organization_id=p_organization_id
 order by case a.status when 'pending' then 0 when 'waitlisted' then 1 when 'accepted' then 2 else 3 end,a.created_at desc;
end;
$function$;

REVOKE ALL ON FUNCTION public.list_delivery_company_applications(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.list_delivery_company_applications(uuid) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.list_delivery_company_applications(uuid) TO "service_role";

CREATE OR REPLACE FUNCTION public.list_my_delivery_company_applications()
 RETURNS TABLE(application_id uuid, organization_id uuid, company_name text, company_city text, status text, applicant_note text, company_note text, created_at timestamp with time zone, updated_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid := (select auth.uid());
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 return query
 select a.id,a.organization_id,o.name,o.city,a.status,a.applicant_note,a.company_note,a.created_at,a.updated_at
 from public.delivery_company_applications a join public.organizations o on o.id=a.organization_id
 where a.courier_user_id=v_user order by a.created_at desc;
end;
$function$;

REVOKE ALL ON FUNCTION public.list_my_delivery_company_applications() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.list_my_delivery_company_applications() TO "authenticated";
GRANT EXECUTE ON FUNCTION public.list_my_delivery_company_applications() TO "service_role";

CREATE OR REPLACE FUNCTION public.list_my_delivery_company_memberships()
 RETURNS TABLE(organization_id uuid, organization_name text, member_role text, member_code text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select m.organization_id,o.name,m.member_role,m.member_code
 from public.memberships m join public.organizations o on o.id=m.organization_id
 where m.user_id=(select auth.uid()) and m.member_role='staff' and o.account_type='delivery_company'
 order by o.name;
$function$;

REVOKE ALL ON FUNCTION public.list_my_delivery_company_memberships() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.list_my_delivery_company_memberships() TO "authenticated";
GRANT EXECUTE ON FUNCTION public.list_my_delivery_company_memberships() TO "service_role";

CREATE OR REPLACE FUNCTION public.list_my_platform_courier_hours()
 RETURNS TABLE(weekday smallint, opens_at time without time zone, closes_at time without time zone, is_off boolean, timezone text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select h.weekday,h.opens_at,h.closes_at,h.is_off,h.timezone
 from public.platform_courier_operating_hours h where h.user_id=(select auth.uid()) order by h.weekday;
$function$;

REVOKE ALL ON FUNCTION public.list_my_platform_courier_hours() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.list_my_platform_courier_hours() TO "authenticated";
GRANT EXECUTE ON FUNCTION public.list_my_platform_courier_hours() TO "service_role";

CREATE OR REPLACE FUNCTION public.list_my_platform_courier_leave_requests()
 RETURNS TABLE(id uuid, request_type text, starts_at timestamp with time zone, ends_at timestamp with time zone, reason text, status text, review_reason text, created_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select l.id,l.request_type,l.starts_at,l.ends_at,l.reason,l.status,l.review_reason,l.created_at
 from public.platform_courier_leave_requests l where l.courier_user_id=(select auth.uid())
 order by l.created_at desc limit 50;
$function$;

REVOKE ALL ON FUNCTION public.list_my_platform_courier_leave_requests() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.list_my_platform_courier_leave_requests() TO "authenticated";
GRANT EXECUTE ON FUNCTION public.list_my_platform_courier_leave_requests() TO "service_role";

CREATE OR REPLACE FUNCTION public.list_my_platform_courier_payouts()
 RETURNS TABLE(id uuid, amount_egp numeric, note text, status text, review_note text, created_at timestamp with time zone, paid_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select p.id,p.amount_egp,p.note,p.status,p.review_note,p.created_at,p.paid_at
 from public.platform_courier_payout_requests p where p.courier_user_id=(select auth.uid())
 order by p.created_at desc limit 50;
$function$;

REVOKE ALL ON FUNCTION public.list_my_platform_courier_payouts() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.list_my_platform_courier_payouts() TO "authenticated";
GRANT EXECUTE ON FUNCTION public.list_my_platform_courier_payouts() TO "service_role";

CREATE OR REPLACE FUNCTION public.list_my_platform_courier_wallet_entries()
 RETURNS TABLE(id uuid, entry_type text, amount_egp numeric, status text, description text, created_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select l.id,l.entry_type,l.amount_egp,l.status,l.description,l.created_at
 from public.platform_courier_wallet_ledger l where l.courier_user_id=(select auth.uid())
 order by l.created_at desc limit 50;
$function$;

REVOKE ALL ON FUNCTION public.list_my_platform_courier_wallet_entries() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.list_my_platform_courier_wallet_entries() TO "authenticated";
GRANT EXECUTE ON FUNCTION public.list_my_platform_courier_wallet_entries() TO "service_role";

CREATE OR REPLACE FUNCTION public.list_my_platform_delivery_tasks()
 RETURNS TABLE(assignment_id uuid, delivery_request_id uuid, request_title text, request_details text, request_city text, delivery_priority text, assignment_status text, offered_at timestamp with time zone, attempt_expires_at timestamp with time zone, attempt_number integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select a.id,a.delivery_request_id,r.title,r.details,r.city,r.delivery_priority,
  a.status,a.offered_at,d.expires_at,d.attempt_number
 from public.platform_delivery_assignments a
 join public.service_requests r on r.id=a.delivery_request_id
 left join lateral (
  select x.expires_at,x.attempt_number from public.platform_delivery_dispatch_attempts x
  where x.assignment_id=a.id and x.courier_user_id=(select auth.uid())
  order by x.attempt_number desc limit 1
 ) d on true
 where a.courier_user_id=(select auth.uid())
   and (a.status<>'offered' or d.expires_at>now())
 order by a.offered_at desc limit 50;
$function$;

REVOKE ALL ON FUNCTION public.list_my_platform_delivery_tasks() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.list_my_platform_delivery_tasks() TO "authenticated";
GRANT EXECUTE ON FUNCTION public.list_my_platform_delivery_tasks() TO "service_role";

CREATE OR REPLACE FUNCTION public.list_open_job_organizations()
 RETURNS TABLE(organization_id uuid, organization_name text, account_type text, description text, city text, service_areas text[], is_verified boolean, application_id uuid, application_status text, job_title text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=(select auth.uid());
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 return query select o.id,o.name,o.account_type,o.description,o.city,o.service_areas,o.is_verified,
  a.id,a.status,a.job_title
 from public.organizations o
 left join lateral(select x.id,x.status,x.job_title from public.organization_job_applications x
  where x.organization_id=o.id and x.applicant_user_id=v_user order by x.created_at desc limit 1) a on true
 where o.is_listed=true and o.account_type not in ('customer','delivery_company')
 and not exists(select 1 from public.memberships m where m.organization_id=o.id and m.user_id=v_user)
 order by o.is_verified desc,o.name;
end;
$function$;

REVOKE ALL ON FUNCTION public.list_open_job_organizations() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.list_open_job_organizations() TO "authenticated";
GRANT EXECUTE ON FUNCTION public.list_open_job_organizations() TO "service_role";

CREATE OR REPLACE FUNCTION public.list_organization_job_applications(p_organization_id uuid)
 RETURNS TABLE(application_id uuid, applicant_user_id uuid, email text, applicant_name text, applicant_phone text, job_title text, applicant_note text, experience_years numeric, skills text[], status text, organization_note text, created_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if (select auth.uid()) is null or not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
  raise exception 'Organization manager access required' using errcode='42501';
 end if;
 return query select a.id,a.applicant_user_id,u.email::text,a.applicant_name,a.applicant_phone,a.job_title,
 a.applicant_note,a.experience_years,a.skills,a.status,a.organization_note,a.created_at
 from public.organization_job_applications a join auth.users u on u.id=a.applicant_user_id
 where a.organization_id=p_organization_id
 order by case a.status when 'pending' then 0 when 'waitlisted' then 1 when 'accepted' then 2 else 3 end,a.created_at desc;
end;
$function$;

REVOKE ALL ON FUNCTION public.list_organization_job_applications(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.list_organization_job_applications(uuid) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.list_organization_job_applications(uuid) TO "service_role";

CREATE OR REPLACE FUNCTION public.record_platform_ad_event(p_campaign_id uuid, p_event_type text, p_visitor_key uuid)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
AS $function$
  select private.record_platform_ad_event(p_campaign_id,p_event_type,p_visitor_key);
$function$;

REVOKE ALL ON FUNCTION public.record_platform_ad_event(uuid,text,uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.record_platform_ad_event(uuid,text,uuid) TO "anon";
GRANT EXECUTE ON FUNCTION public.record_platform_ad_event(uuid,text,uuid) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.record_platform_ad_event(uuid,text,uuid) TO "service_role";

CREATE OR REPLACE FUNCTION public.register_platform_courier(p_display_name text, p_phone text, p_vehicle_type text, p_service_areas text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=(select auth.uid());v_status text;v_areas text[];
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if length(trim(coalesce(p_display_name,'')))<3 then raise exception 'الاسم بالكامل مطلوب'; end if;
 if length(trim(coalesce(p_phone,'')))<7 then raise exception 'رقم هاتف صحيح مطلوب'; end if;
 if exists(select 1 from public.memberships m join public.organizations o on o.id=m.organization_id
  where m.user_id=v_user and o.account_type='delivery_company' and m.member_role in ('owner','staff')) then
  raise exception 'هذا الحساب مرتبط حاليًا بشركة توصيل. استخدم حسابًا مستقلًا لفريق معارف الحر.';
 end if;
 select array_agg(distinct trim(x)) into v_areas
 from unnest(coalesce(p_service_areas,'{}'::text[])) x
 where length(trim(x))>=2;
 if coalesce(cardinality(v_areas),0)=0 then raise exception 'حدد منطقة عمل واحدة على الأقل حتى نرشح لك الطلبات القريبة'; end if;
 if cardinality(v_areas)>20 then raise exception 'يمكن تحديد 20 منطقة عمل كحد أقصى'; end if;
 insert into public.platform_courier_profiles(user_id,display_name,phone,vehicle_type,service_areas)
 values(v_user,trim(p_display_name),trim(p_phone),coalesce(nullif(trim(p_vehicle_type),''),'غير محدد'),v_areas)
 on conflict(user_id) do update set display_name=excluded.display_name,phone=excluded.phone,
  vehicle_type=excluded.vehicle_type,service_areas=excluded.service_areas,updated_at=now()
 where public.platform_courier_profiles.approval_status in ('pending','rejected');
 select approval_status into v_status from public.platform_courier_profiles where user_id=v_user;
 return jsonb_build_object('status',v_status,'message',case when v_status='approved' then 'حسابك معتمد بالفعل' else 'تم استلام طلب تسجيلك كمندوب حر للمراجعة' end);
end;
$function$;

REVOKE ALL ON FUNCTION public.register_platform_courier(text,text,text,text[]) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.register_platform_courier(text,text,text,text[]) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.register_platform_courier(text,text,text,text[]) TO "service_role";

CREATE OR REPLACE FUNCTION public.request_delivery_handoff_code(p_assignment_id uuid, p_source text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth', 'private', 'extensions', 'pg_temp'
AS $function$
declare v_request uuid;v_courier uuid;v_status text;v_requester uuid;v_bytes bytea;v_rand bigint;v_code text;v_hash text;v_expiry timestamptz;v_old public.delivery_handoff_codes%rowtype;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if p_source='company' then
  select delivery_request_id,courier_user_id,status into v_request,v_courier,v_status from public.delivery_courier_assignments where id=p_assignment_id for update;
 elsif p_source='platform' then
  select delivery_request_id,courier_user_id,status into v_request,v_courier,v_status from public.platform_delivery_assignments where id=p_assignment_id for update;
 else raise exception 'مصدر المهمة غير صالح'; end if;
 if v_courier is distinct from auth.uid() or v_status<>'heading_to_customer' then raise exception 'يمكن طلب رمز التسليم بعد الوصول لمرحلة التوجه للمستلم فقط'; end if;
 select created_by into v_requester from public.service_requests where id=v_request and request_type='delivery';
 if v_requester is null then raise exception 'بيانات صاحب الطلب غير متاحة'; end if;
 select * into v_old from public.delivery_handoff_codes where assignment_source=p_source and assignment_id=p_assignment_id for update;
 if found and v_old.used_at is not null then raise exception 'تم استخدام رمز التسليم بالفعل'; end if;
 if found and v_old.sent_at>now()-interval '90 seconds' then raise exception 'تم إرسال الرمز مؤخرًا؛ انتظر قليلًا قبل إعادة الإرسال'; end if;
 v_bytes:=extensions.gen_random_bytes(4);
 v_rand:=('x'||encode(v_bytes,'hex'))::bit(32)::bigint;
 v_code:=lpad((100000+(v_rand%900000))::text,6,'0');
 v_hash:=encode(extensions.digest(v_code,'sha256'),'hex');
 v_expiry:=now()+interval '30 minutes';
 insert into public.delivery_handoff_codes(assignment_source,assignment_id,delivery_request_id,courier_user_id,requester_user_id,code_hash,sent_at,expires_at,used_at)
 values(p_source,p_assignment_id,v_request,auth.uid(),v_requester,v_hash,now(),v_expiry,null)
 on conflict(assignment_source,assignment_id) do update set code_hash=excluded.code_hash,sent_at=now(),expires_at=excluded.expires_at,used_at=null,updated_at=now();
 perform private.queue_maaref_notification(v_requester,'delivery_handoff_code:'||p_source||':'||p_assignment_id::text||':'||to_char(now(),'YYYYMMDDHH24MI'),
  'delivery_handoff','رمز تأكيد تسليم طلبك',
  'رمز تسليم طلبك هو: '||v_code||'. أعطه للمندوب بعد استلام الطرد فقط. الرمز صالح لمدة 30 دقيقة ولا تشاركه قبل استلامك للطلب.',
  'customer.html',jsonb_build_object('request_id',v_request,'assignment_id',p_assignment_id,'expires_at',v_expiry));
 return jsonb_build_object('sent',true,'expires_at',v_expiry,'message','تم إرسال الرمز إلى العميل');
end $function$;

REVOKE ALL ON FUNCTION public.request_delivery_handoff_code(uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.request_delivery_handoff_code(uuid,text) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.request_delivery_handoff_code(uuid,text) TO "service_role";

CREATE OR REPLACE FUNCTION public.request_platform_courier_payout(p_amount_egp numeric, p_note text DEFAULT ''::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=(select auth.uid());v_wallet jsonb;v_id uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 perform 1 from public.platform_courier_profiles p where p.user_id=v_user and p.approval_status='approved' for update;
 if not found then raise exception 'حساب المندوب الحر غير معتمد'; end if;
 if p_amount_egp is null or p_amount_egp<=0 then raise exception 'أدخل مبلغ سحب صحيح'; end if;
 v_wallet:=public.get_my_platform_courier_wallet_summary();
 if p_amount_egp>(v_wallet->>'available_balance')::numeric then raise exception 'الرصيد المتاح لا يكفي لهذا السحب'; end if;
 insert into public.platform_courier_payout_requests(courier_user_id,amount_egp,note)
 values(v_user,p_amount_egp,left(coalesce(p_note,''),300)) returning id into v_id;
 perform private.queue_maaref_notification(v_user,'platform-courier-payout-request:'||v_id::text,'finance',
  'تم استلام طلب سحبك','تم إرسال طلب السحب إلى إدارة معارف للمراجعة.','courier.html',
  jsonb_build_object('payout_request_id',v_id,'amount_egp',p_amount_egp));
 return v_id;
end;
$function$;

REVOKE ALL ON FUNCTION public.request_platform_courier_payout(numeric,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.request_platform_courier_payout(numeric,text) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.request_platform_courier_payout(numeric,text) TO "service_role";

CREATE OR REPLACE FUNCTION public.respond_to_platform_delivery_offer(p_assignment_id uuid, p_decision text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid := (select auth.uid()); v_a public.platform_delivery_assignments%rowtype; v_d public.platform_delivery_dispatch_attempts%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_decision not in ('accepted','declined') then raise exception 'Invalid decision'; end if;
 select * into v_a from public.platform_delivery_assignments where id=p_assignment_id for update;
 if v_a.id is null or v_a.courier_user_id<>v_user then raise exception 'هذه المهمة ليست مسندة إليك' using errcode='42501'; end if;
 if v_a.status<>'offered' then return jsonb_build_object('state',v_a.status); end if;
 select * into v_d from public.platform_delivery_dispatch_attempts where assignment_id=v_a.id and courier_user_id=v_user and outcome='offered' order by attempt_number desc limit 1 for update;
 if v_d.id is null or v_d.expires_at<=now() then
  if v_d.id is not null then update public.platform_delivery_dispatch_attempts set outcome='no_response',responded_at=now() where id=v_d.id; end if;
  update public.platform_delivery_assignments set status='declined',responded_at=now(),updated_at=now() where id=v_a.id;
  insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type,details) values(v_a.id,v_user,'offer_expired','{"response_seconds":45}');
  return jsonb_build_object('state','expired');
 end if;
 update public.platform_delivery_dispatch_attempts set outcome=case when p_decision='accepted' then 'accepted' else 'rejected' end,responded_at=now() where id=v_d.id;
 update public.platform_delivery_assignments set status=p_decision,responded_at=now(),updated_at=now() where id=v_a.id;
 insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type,details) values(v_a.id,v_user,p_decision,jsonb_build_object('attempt_number',v_d.attempt_number));
 if p_decision='accepted' then
  update public.service_requests set status='in_progress',updated_at=now() where id=v_a.delivery_request_id and status='open';
  perform private.queue_maaref_notification((select created_by from public.service_requests where id=v_a.delivery_request_id),
   'platform-delivery-accepted:'||v_a.delivery_request_id::text,'delivery','تم تأكيد مندوب طلبك',
   'قبل مندوب معارف الحر تنفيذ طلب التوصيل وسيبدأ متابعة الاستلام.','customer.html',
   jsonb_build_object('request_id',v_a.delivery_request_id,'assignment_id',v_a.id));
 else
  perform public.dispatch_next_platform_courier(v_a.delivery_request_id);
 end if;
 return jsonb_build_object('state',p_decision);
end;
$function$;

REVOKE ALL ON FUNCTION public.respond_to_platform_delivery_offer(uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.respond_to_platform_delivery_offer(uuid,text) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.respond_to_platform_delivery_offer(uuid,text) TO "service_role";

CREATE OR REPLACE FUNCTION public.review_delivery_company_application(p_application_id uuid, p_decision text, p_company_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_app public.delivery_company_applications%rowtype; v_org public.organizations%rowtype; v_actor uuid:=(select auth.uid());
begin
 select * into v_app from public.delivery_company_applications where id=p_application_id for update;
 if v_actor is null or v_app.id is null or not private.has_org_role(v_app.organization_id,array['owner','admin','manager']) then
  raise exception 'Delivery company manager access required' using errcode='42501';
 end if;
 if p_decision not in ('accepted','rejected','waitlisted') then raise exception 'Invalid application decision'; end if;
 if v_app.status not in ('pending','waitlisted') then raise exception 'This application has already been processed'; end if;
 select * into v_org from public.organizations where id=v_app.organization_id;
 if p_decision='accepted' then
  insert into public.memberships(organization_id,user_id,member_role)
  values(v_app.organization_id,v_app.courier_user_id,'staff')
  on conflict(organization_id,user_id) do nothing;
  insert into public.delivery_courier_presence(organization_id,user_id,is_available)
  values(v_app.organization_id,v_app.courier_user_id,false)
  on conflict(organization_id,user_id) do nothing;
  insert into public.delivery_courier_profiles(
   organization_id,courier_user_id,display_name,phone,vehicle_type,service_areas,company_notes,company_status
  ) values(
   v_app.organization_id,v_app.courier_user_id,
   coalesce(nullif(trim(v_app.applicant_name),''),'مندوب'),
   coalesce(nullif(trim(v_app.applicant_phone),''),''),
   coalesce(nullif(trim(v_app.vehicle_type),''),''),
   coalesce(v_app.service_areas,'{}'::text[]),
   left(coalesce(nullif(trim(p_company_note),''),nullif(trim(v_app.company_note),''),''),1000),
   'active'
  )
  on conflict(organization_id,courier_user_id) do update set
   display_name=case when nullif(trim(excluded.display_name),'') is not null and excluded.display_name<>'مندوب' then excluded.display_name else public.delivery_courier_profiles.display_name end,
   phone=case when nullif(trim(excluded.phone),'') is not null then excluded.phone else public.delivery_courier_profiles.phone end,
   vehicle_type=case when nullif(trim(excluded.vehicle_type),'') is not null then excluded.vehicle_type else public.delivery_courier_profiles.vehicle_type end,
   service_areas=case when cardinality(excluded.service_areas)>0 then excluded.service_areas else public.delivery_courier_profiles.service_areas end,
   company_notes=case when nullif(trim(excluded.company_notes),'') is not null then excluded.company_notes else public.delivery_courier_profiles.company_notes end,
   company_status='active',updated_at=now();
 end if;
 update public.delivery_company_applications set status=p_decision,
  company_note=left(nullif(trim(p_company_note),''),1200),reviewed_by=v_actor,reviewed_at=now(),updated_at=now()
 where id=p_application_id;
 insert into public.delivery_company_application_events(application_id,actor_user_id,from_status,to_status,note)
 values(p_application_id,v_actor,v_app.status,p_decision,left(nullif(trim(p_company_note),''),1200));
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(v_app.courier_user_id,'delivery_application_decision:'||v_app.id::text,'delivery',
  case p_decision when 'accepted' then 'تم قبول طلب انضمامك' when 'waitlisted' then 'تم وضعك في قائمة الانتظار' else 'تم رفض طلب انضمامك' end,
  case p_decision when 'accepted' then 'وافقت شركة '||v_org.name||' على انضمامك. تم تجهيز ملف المندوب ويمكنك الآن فتح بوابة المندوب.' when 'waitlisted' then 'وضعت شركة '||v_org.name||' طلبك في قائمة الانتظار.' else 'راجِع ملاحظة الشركة لمعرفة سبب القرار.' end,
  'courier.html',jsonb_build_object('organization_id',v_app.organization_id,'application_id',v_app.id,'status',p_decision,'company_note',nullif(trim(p_company_note),'')));
 return jsonb_build_object('success',true,'application_id',p_application_id,'status',p_decision,'organization_id',v_app.organization_id);
end;
$function$;

REVOKE ALL ON FUNCTION public.review_delivery_company_application(uuid,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.review_delivery_company_application(uuid,text,text) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.review_delivery_company_application(uuid,text,text) TO "service_role";

CREATE OR REPLACE FUNCTION public.review_organization_job_application(p_application_id uuid, p_decision text, p_organization_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.organization_job_applications%rowtype;v_actor uuid:=(select auth.uid());v_name text;
begin
 select * into a from public.organization_job_applications where id=p_application_id for update;
 if v_actor is null or a.id is null or not private.has_org_role(a.organization_id,array['owner','admin','manager']) then
  raise exception 'Organization manager access required' using errcode='42501';
 end if;
 if p_decision not in ('accepted','rejected','waitlisted') then raise exception 'Invalid decision'; end if;
 if a.status not in ('pending','waitlisted') then raise exception 'Application already processed'; end if;
 if p_decision='accepted' then
  insert into public.memberships(organization_id,user_id,member_role) values(a.organization_id,a.applicant_user_id,'staff')
  on conflict(organization_id,user_id) do nothing;
 end if;
 update public.organization_job_applications set status=p_decision,organization_note=left(nullif(trim(p_organization_note),''),1200),
 reviewed_by=v_actor,reviewed_at=now(),updated_at=now() where id=a.id;
 select name into v_name from public.organizations where id=a.organization_id;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(a.applicant_user_id,'job_application_decision:'||a.id::text,'organization',
 case p_decision when 'accepted' then 'تم قبول طلب انضمامك' when 'waitlisted' then 'تم وضع طلبك في الانتظار' else 'تم رفض طلبك' end,
 'ردت جهة '||v_name||' على طلبك: '||case p_decision when 'accepted' then 'مقبول' when 'waitlisted' then 'قائمة الانتظار' else 'مرفوض' end,
 'courier.html',jsonb_build_object('organization_id',a.organization_id,'application_id',a.id,'status',p_decision,'member_code',(select member_code from public.memberships where organization_id=a.organization_id and user_id=a.applicant_user_id)));
 return jsonb_build_object('success',true,'status',p_decision);
end;
$function$;

REVOKE ALL ON FUNCTION public.review_organization_job_application(uuid,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.review_organization_job_application(uuid,text,text) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.review_organization_job_application(uuid,text,text) TO "service_role";

CREATE OR REPLACE FUNCTION public.save_company_courier_profile(p_organization_id uuid, p_courier_user_id uuid, p_display_name text DEFAULT ''::text, p_phone text DEFAULT ''::text, p_vehicle_type text DEFAULT ''::text, p_vehicle_model text DEFAULT ''::text, p_vehicle_color text DEFAULT ''::text, p_vehicle_plate text DEFAULT ''::text, p_service_areas text[] DEFAULT '{}'::text[], p_company_notes text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_old public.delivery_courier_profiles%rowtype; v_event text;
begin
 if not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
   raise exception 'Company manager access required' using errcode='42501';
 end if;
 if not exists(select 1 from public.memberships m where m.organization_id=p_organization_id and m.user_id=p_courier_user_id and m.member_role='staff') then
   raise exception 'Courier is not an active member of this company';
 end if;
 select * into v_old from public.delivery_courier_profiles
 where organization_id=p_organization_id and courier_user_id=p_courier_user_id for update;
 v_event := case when v_old.courier_user_id is null then 'profile_created' else 'profile_updated' end;
 insert into public.delivery_courier_profiles(
  organization_id,courier_user_id,display_name,phone,vehicle_type,vehicle_model,vehicle_color,vehicle_plate,service_areas,company_notes,updated_at
 ) values (
  p_organization_id,p_courier_user_id,left(coalesce(p_display_name,''),120),left(coalesce(p_phone,''),40),
  left(coalesce(p_vehicle_type,''),60),left(coalesce(p_vehicle_model,''),100),left(coalesce(p_vehicle_color,''),40),
  left(coalesce(p_vehicle_plate,''),40),
  coalesce((select array_agg(left(trim(x),80)) from unnest(coalesce(p_service_areas,'{}')) x where trim(x)<>''),'{}'),
  left(coalesce(p_company_notes,''),1000),now()
 )
 on conflict(organization_id,courier_user_id) do update set
  display_name=excluded.display_name,phone=excluded.phone,vehicle_type=excluded.vehicle_type,
  vehicle_model=excluded.vehicle_model,vehicle_color=excluded.vehicle_color,vehicle_plate=excluded.vehicle_plate,
  service_areas=excluded.service_areas,company_notes=excluded.company_notes,updated_at=now();
 insert into public.delivery_courier_profile_events(organization_id,courier_user_id,actor_user_id,event_type)
 values(p_organization_id,p_courier_user_id,(select auth.uid()),v_event);
 return jsonb_build_object('success',true);
end;
$function$;

REVOKE ALL ON FUNCTION public.save_company_courier_profile(uuid,uuid,text,text,text,text,text,text,text[],text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.save_company_courier_profile(uuid,uuid,text,text,text,text,text,text,text[],text) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.save_company_courier_profile(uuid,uuid,text,text,text,text,text,text,text[],text) TO "service_role";

CREATE OR REPLACE FUNCTION public.save_my_platform_courier_hours(p_hours jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=(select auth.uid()); v_count integer;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not exists(select 1 from public.platform_courier_profiles p where p.user_id=v_user and p.approval_status='approved') then
  raise exception 'اعتماد حساب المندوب مطلوب قبل تعديل الوردية' using errcode='42501';
 end if;
 if jsonb_typeof(p_hours)<>'array' or jsonb_array_length(p_hours)<>7 then raise exception 'يجب إرسال جدول الأيام السبعة'; end if;
 insert into public.platform_courier_operating_hours(user_id,weekday,opens_at,closes_at,is_off,timezone)
 select v_user,x.weekday,x.opens_at,x.closes_at,x.is_off,'Africa/Cairo'
 from jsonb_to_recordset(p_hours) as x(weekday smallint,opens_at time,closes_at time,is_off boolean)
 on conflict(user_id,weekday) do update set opens_at=excluded.opens_at,closes_at=excluded.closes_at,
  is_off=excluded.is_off,timezone='Africa/Cairo',updated_at=now();
 get diagnostics v_count=row_count;
 return v_count;
end;
$function$;

REVOKE ALL ON FUNCTION public.save_my_platform_courier_hours(jsonb) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.save_my_platform_courier_hours(jsonb) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.save_my_platform_courier_hours(jsonb) TO "service_role";

CREATE OR REPLACE FUNCTION public.set_company_courier_status(p_organization_id uuid, p_courier_user_id uuid, p_status text, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_old text;
begin
 if not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
  raise exception 'Company manager access required' using errcode='42501';
 end if;
 if p_status not in ('active','suspended') then raise exception 'Invalid courier status'; end if;
 if not exists(select 1 from public.memberships m where m.organization_id=p_organization_id and m.user_id=p_courier_user_id and m.member_role='staff') then
  raise exception 'Courier is not an active member of this company';
 end if;
 select company_status into v_old from public.delivery_courier_profiles
 where organization_id=p_organization_id and courier_user_id=p_courier_user_id for update;
 insert into public.delivery_courier_profiles(organization_id,courier_user_id,company_status)
 values(p_organization_id,p_courier_user_id,p_status)
 on conflict(organization_id,courier_user_id) do update set company_status=excluded.company_status,updated_at=now();
 if p_status='suspended' then
  update public.delivery_courier_presence set is_available=false,updated_at=now()
  where organization_id=p_organization_id and user_id=p_courier_user_id;
 end if;
 insert into public.delivery_courier_profile_events(organization_id,courier_user_id,actor_user_id,event_type,details)
 values(p_organization_id,p_courier_user_id,(select auth.uid()),
  case when p_status='suspended' then 'suspended' else 'reactivated' end,
  jsonb_build_object('previous_status',coalesce(v_old,'active'),'reason',left(coalesce(p_reason,''),500)));
 return jsonb_build_object('success',true,'status',p_status);
end;
$function$;

REVOKE ALL ON FUNCTION public.set_company_courier_status(uuid,uuid,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.set_company_courier_status(uuid,uuid,text,text) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.set_company_courier_status(uuid,uuid,text,text) TO "service_role";

CREATE OR REPLACE FUNCTION public.set_platform_courier_presence(p_is_available boolean, p_latitude double precision, p_longitude double precision, p_city text, p_location_permission text DEFAULT 'granted'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid := (select auth.uid()); v_approval text; v_active_task boolean;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select approval_status into v_approval from public.platform_courier_profiles where user_id=v_user;
 if v_approval is null then raise exception 'حساب المندوب الحر غير موجود' using errcode='42501'; end if;
 select exists(select 1 from public.platform_delivery_assignments a where a.courier_user_id=v_user
  and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer')) into v_active_task;
 if p_location_permission not in ('unknown','granted','denied','disabled') then raise exception 'Invalid location permission'; end if;
 if p_is_available and (p_latitude is null or p_longitude is null or p_location_permission<>'granted') then raise exception 'يجب تفعيل الموقع ومنح الإذن قبل استقبال المهام'; end if;
 if p_is_available and v_approval<>'approved' and not v_active_task then raise exception 'حساب المندوب الحر يحتاج اعتماد الإدارة أولاً' using errcode='42501'; end if;
 if p_is_available and not public.is_platform_courier_scheduled_now(v_user) and not v_active_task then
  raise exception 'خارج ساعات العمل أو لديك إجازة معتمدة؛ لا يمكن استقبال مهام جديدة';
 end if;
 insert into public.platform_courier_presence(user_id,is_available,current_latitude,current_longitude,current_city,location_permission,last_seen_at,updated_at)
 values(v_user,p_is_available,p_latitude,p_longitude,nullif(trim(p_city),''),p_location_permission,now(),now())
 on conflict(user_id) do update set is_available=excluded.is_available,
  current_latitude=case when excluded.current_latitude is not null then excluded.current_latitude else public.platform_courier_presence.current_latitude end,
  current_longitude=case when excluded.current_longitude is not null then excluded.current_longitude else public.platform_courier_presence.current_longitude end,
  current_city=coalesce(excluded.current_city,public.platform_courier_presence.current_city),
  location_permission=excluded.location_permission,last_seen_at=now(),updated_at=now();
 return jsonb_build_object('available',p_is_available,'last_seen_at',now());
end;
$function$;

REVOKE ALL ON FUNCTION public.set_platform_courier_presence(boolean,double precision,double precision,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.set_platform_courier_presence(boolean,double precision,double precision,text,text) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.set_platform_courier_presence(boolean,double precision,double precision,text,text) TO "service_role";

CREATE OR REPLACE FUNCTION public.submit_delivery_company_application(p_organization_id uuid, p_applicant_note text DEFAULT NULL::text, p_vehicle_type text DEFAULT NULL::text, p_city text DEFAULT NULL::text, p_experience_years numeric DEFAULT NULL::numeric, p_service_areas text[] DEFAULT '{}'::text[], p_applicant_name text DEFAULT NULL::text, p_applicant_phone text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid := (select auth.uid()); v_id uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not exists(select 1 from public.organizations where id=p_organization_id and account_type='delivery_company' and is_listed=true) then
  raise exception 'Delivery company is unavailable';
 end if;
 if exists(select 1 from public.memberships where organization_id=p_organization_id and user_id=v_user) then
  raise exception 'You are already a member of this company';
 end if;
 if p_experience_years is not null and p_experience_years not between 0 and 60 then raise exception 'Invalid experience years'; end if;
 select id into v_id from public.delivery_company_applications
 where organization_id=p_organization_id and courier_user_id=v_user and status in ('pending','waitlisted')
 order by created_at desc limit 1;
 if v_id is not null then return v_id; end if;
 insert into public.delivery_company_applications(
  organization_id,courier_user_id,applicant_name,applicant_phone,applicant_note,
  vehicle_type,city,experience_years,service_areas,status
 ) values(
  p_organization_id,v_user,left(nullif(trim(p_applicant_name),''),120),
  left(nullif(trim(p_applicant_phone),''),30),left(nullif(trim(p_applicant_note),''),1200),
  left(nullif(trim(p_vehicle_type),''),80),left(nullif(trim(p_city),''),120),
  p_experience_years,coalesce(p_service_areas,'{}'),'pending'
 ) returning id into v_id;
 insert into public.delivery_company_application_events(application_id,actor_user_id,from_status,to_status,note)
 values(v_id,v_user,null,'pending','تم إرسال طلب الانضمام');
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 select m.user_id,'delivery_join_request:'||v_id::text,'delivery','طلب انضمام مندوب جديد',
  'مندوب جديد أرسل طلبًا للانضمام إلى شركة '||o.name,
  'provider.html',jsonb_build_object('organization_id',o.id,'application_id',v_id)
 from public.memberships m join public.organizations o on o.id=m.organization_id
 where m.organization_id=p_organization_id and m.member_role in ('owner','admin','manager');
 return v_id;
end;
$function$;

REVOKE ALL ON FUNCTION public.submit_delivery_company_application(uuid,text,text,text,numeric,text[],text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.submit_delivery_company_application(uuid,text,text,text,numeric,text[],text,text) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.submit_delivery_company_application(uuid,text,text,text,numeric,text[],text,text) TO "service_role";

CREATE OR REPLACE FUNCTION public.submit_organization_job_application(p_organization_id uuid, p_job_title text DEFAULT NULL::text, p_applicant_name text DEFAULT NULL::text, p_applicant_phone text DEFAULT NULL::text, p_applicant_note text DEFAULT NULL::text, p_experience_years numeric DEFAULT NULL::numeric, p_skills text[] DEFAULT '{}'::text[])
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=(select auth.uid());v_id uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not exists(select 1 from public.organizations where id=p_organization_id and is_listed=true and account_type in ('company','workshop','business','service_provider')) then
  raise exception 'Organization is not accepting applications';
 end if;
 if exists(select 1 from public.memberships where organization_id=p_organization_id and user_id=v_user) then raise exception 'Already a member'; end if;
 if p_experience_years is not null and p_experience_years not between 0 and 60 then raise exception 'Invalid experience'; end if;
 select id into v_id from public.organization_job_applications
 where organization_id=p_organization_id and applicant_user_id=v_user and coalesce(job_title,'')=coalesce(p_job_title,'')
 and status in ('pending','waitlisted') limit 1;
 if v_id is not null then return v_id; end if;
 insert into public.organization_job_applications(organization_id,applicant_user_id,job_title,applicant_name,applicant_phone,applicant_note,experience_years,skills)
 values(p_organization_id,v_user,left(nullif(trim(p_job_title),''),120),left(nullif(trim(p_applicant_name),''),120),
 left(nullif(trim(p_applicant_phone),''),30),left(nullif(trim(p_applicant_note),''),1200),p_experience_years,coalesce(p_skills,'{}'))
 returning id into v_id;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 select m.user_id,'job_application:'||v_id::text,'organization','طلب توظيف جديد',
 'تم استلام طلب انضمام جديد إلى '||o.name,'provider.html',jsonb_build_object('organization_id',o.id,'application_id',v_id)
 from public.memberships m join public.organizations o on o.id=m.organization_id
 where m.organization_id=p_organization_id and m.member_role in ('owner','admin','manager');
 return v_id;
end;
$function$;

REVOKE ALL ON FUNCTION public.submit_organization_job_application(uuid,text,text,text,text,numeric,text[]) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.submit_organization_job_application(uuid,text,text,text,text,numeric,text[]) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.submit_organization_job_application(uuid,text,text,text,text,numeric,text[]) TO "service_role";

CREATE OR REPLACE FUNCTION public.update_platform_delivery_status(p_assignment_id uuid, p_next_status text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth', 'private', 'pg_temp'
AS $function$
declare v_user uuid:=auth.uid();v_a public.platform_delivery_assignments%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select * into v_a from public.platform_delivery_assignments where id=p_assignment_id for update;
 if v_a.id is null or v_a.courier_user_id<>v_user then raise exception 'هذه المهمة ليست مسندة إليك' using errcode='42501'; end if;
 if p_next_status='delivered' and not exists(select 1 from public.delivery_handoff_proofs p where p.assignment_source='platform' and p.assignment_id=p_assignment_id) then raise exception 'يجب تأكيد التسليم برمز العميل وتسجيل إثبات التسليم أولًا'; end if;
 if not ((v_a.status='accepted' and p_next_status='heading_to_pickup') or (v_a.status='heading_to_pickup' and p_next_status='picked_up') or (v_a.status='picked_up' and p_next_status='heading_to_customer') or (v_a.status='heading_to_customer' and p_next_status='delivered') or (v_a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer') and p_next_status='failed')) then raise exception 'تسلسل حالة المهمة غير صحيح'; end if;
 update public.platform_delivery_assignments set status=p_next_status,picked_up_at=case when p_next_status='picked_up' then now() else picked_up_at end,delivered_at=case when p_next_status='delivered' then now() else delivered_at end,updated_at=now() where id=v_a.id;
 insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type) values(v_a.id,v_user,p_next_status);
 if p_next_status='delivered' then
  update public.service_requests set status='completed',updated_at=now() where id=v_a.delivery_request_id and status in ('open','in_progress');
  perform private.queue_maaref_notification((select created_by from public.service_requests where id=v_a.delivery_request_id),'platform-delivery-complete:'||v_a.delivery_request_id::text,'delivery','تم تسليم طلب التوصيل','تم تأكيد تسليم طلبك بواسطة مندوب معارف.','customer.html',jsonb_build_object('request_id',v_a.delivery_request_id,'assignment_id',v_a.id));
 elsif p_next_status='failed' then
  update public.service_requests set status='open',updated_at=now() where id=v_a.delivery_request_id and status='in_progress';
  perform public.dispatch_next_platform_courier(v_a.delivery_request_id);
 end if;
 return jsonb_build_object('state',p_next_status);
end $function$;

REVOKE ALL ON FUNCTION public.update_platform_delivery_status(uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.update_platform_delivery_status(uuid,text) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.update_platform_delivery_status(uuid,text) TO "service_role";

CREATE OR REPLACE FUNCTION public.withdraw_delivery_company_application(p_application_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_app public.delivery_company_applications%rowtype; v_user uuid := (select auth.uid());
begin
 select * into v_app from public.delivery_company_applications where id=p_application_id and courier_user_id=v_user for update;
 if v_user is null or v_app.id is null then raise exception 'Application not found' using errcode='42501'; end if;
 if v_app.status not in ('pending','waitlisted') then raise exception 'Only pending or waitlisted applications can be withdrawn'; end if;
 update public.delivery_company_applications set status='withdrawn',updated_at=now() where id=v_app.id;
 insert into public.delivery_company_application_events(application_id,actor_user_id,from_status,to_status,note)
 values(v_app.id,v_user,v_app.status,'withdrawn','سحب المندوب طلب الانضمام');
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 select m.user_id,'delivery_application_withdrawn:'||v_app.id::text,'delivery','تم سحب طلب انضمام',
  'قام المندوب بسحب طلب الانضمام إلى شركتك.','provider.html',
  jsonb_build_object('organization_id',v_app.organization_id,'application_id',v_app.id)
 from public.memberships m where m.organization_id=v_app.organization_id and m.member_role in ('owner','admin','manager');
end;
$function$;

REVOKE ALL ON FUNCTION public.withdraw_delivery_company_application(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.withdraw_delivery_company_application(uuid) TO "authenticated";
GRANT EXECUTE ON FUNCTION public.withdraw_delivery_company_application(uuid) TO "service_role";

