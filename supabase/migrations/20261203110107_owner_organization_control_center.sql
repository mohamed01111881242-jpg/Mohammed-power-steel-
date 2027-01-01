create or replace function public.admin_manage_organizations(
  p_action text,
  p_payload jsonb default '{}'::jsonb
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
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
$$;

revoke all on function public.admin_manage_organizations(text,jsonb) from public, anon;
grant execute on function public.admin_manage_organizations(text,jsonb) to authenticated;
