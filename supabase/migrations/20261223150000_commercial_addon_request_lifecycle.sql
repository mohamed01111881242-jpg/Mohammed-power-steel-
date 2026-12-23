-- Audited digital-menu add-on request/review/activation lifecycle.
-- Development branch only. Requires the commercial catalog/licensing foundation and
-- tenant membership migrations. Never apply to production without isolated runtime tests.
begin;

create table if not exists commercial.addon_requests (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references commercial.business_tenants(id) on delete restrict,
  product_id uuid not null references commercial.products(id) on delete restrict,
  requested_plan_id uuid references commercial.product_plans(id) on delete restrict,
  requested_by uuid not null references auth.users(id) on delete restrict,
  idempotency_key uuid not null,
  payload_hash text not null check (length(payload_hash)=32 and payload_hash !~ '[^0-9a-f]'),
  request_note text not null default '' check (char_length(request_note) <= 2000),
  requested_configuration jsonb not null default '{}'::jsonb
    check (jsonb_typeof(requested_configuration) = 'object'),
  status text not null default 'submitted'
    check (status in ('submitted','under_review','approved','rejected','needs_information',
      'trial_active','active','complimentary_active','cancel_requested','suspended','expired')),
  decision_mode text check (decision_mode is null or decision_mode in ('paid','trial','complimentary')),
  reviewed_by uuid references auth.users(id) on delete restrict,
  reviewed_at timestamptz,
  decision_note text not null default '' check (char_length(decision_note) <= 2000),
  approved_plan_id uuid references commercial.product_plans(id) on delete restrict,
  activated_license_id uuid references commercial.tenant_licenses(id) on delete restrict,
  activated_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, requested_by, idempotency_key),
  check ((status in ('approved','trial_active','active','complimentary_active')
      and decision_mode is not null and reviewed_by is not null and reviewed_at is not null)
    or status not in ('approved','trial_active','active','complimentary_active')),
  check ((status in ('trial_active','active','complimentary_active') and activated_license_id is not null)
    or status not in ('trial_active','active','complimentary_active'))
);

create index if not exists commercial_addon_requests_tenant_history_idx
  on commercial.addon_requests(tenant_id, created_at desc);
create index if not exists commercial_addon_requests_review_queue_idx
  on commercial.addon_requests(status, created_at)
  where status in ('submitted','under_review','approved');
create unique index if not exists commercial_addon_requests_one_open_product_idx
  on commercial.addon_requests(tenant_id, product_id)
  where status in ('submitted','under_review','approved');

alter table commercial.addon_requests enable row level security;
revoke all on commercial.addon_requests from public, anon, authenticated;
revoke all on schema commercial from anon, authenticated;
revoke all on all tables in schema commercial from anon, authenticated;

create or replace function public.commercial_tenant_list_addon_catalog(p_tenant_id uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $catalog$
declare v_result jsonb;
begin
  if auth.uid() is null or p_tenant_id is null or not exists (
    select 1 from commercial.tenant_memberships tm
    join commercial.business_tenants bt on bt.id=tm.tenant_id
    where tm.tenant_id=p_tenant_id and tm.user_id=auth.uid()
      and tm.membership_status='active' and bt.status='active'
  ) then
    raise exception 'active tenant membership required' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'product_id',p.id,'code',p.code,'name',p.name,'description',p.description,
    'lifecycle_status',p.lifecycle_status,
    'can_request',p.lifecycle_status in ('in_development','pilot','available'),
    'plans',coalesce((
      select jsonb_agg(jsonb_build_object(
        'plan_id',pp.id,'code',pp.code,'name',pp.name,'price',pp.price,
        'currency',pp.currency,'billing_period',pp.billing_period,
        'terms',pp.terms_snapshot
      ) order by pp.price)
      from commercial.product_plans pp
      where pp.product_id=p.id and pp.is_active=true
    ),'[]'::jsonb)
  ) order by p.name),'[]'::jsonb) into v_result
  from commercial.products p
  where p.product_kind='module' and left(p.code,5)='menu_'
    and p.lifecycle_status in ('in_development','pilot','available');
  return v_result;
end;
$catalog$;

create or replace function public.commercial_tenant_submit_addon_request(
  p_tenant_id uuid,
  p_product_id uuid,
  p_idempotency_key uuid,
  p_requested_plan_id uuid default null,
  p_request_note text default '',
  p_requested_configuration jsonb default '{}'::jsonb
) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_tenant_id uuid;
  v_product_kind text;
  v_lifecycle text;
  v_hash text;
  v_existing commercial.addon_requests%rowtype;
  v_id uuid;
begin
  if auth.uid() is null then
    raise exception 'authentication required' using errcode='42501';
  end if;
  if p_tenant_id is null or p_product_id is null or p_idempotency_key is null
     or jsonb_typeof(coalesce(p_requested_configuration,'{}'::jsonb)) <> 'object'
     or char_length(coalesce(p_request_note,'')) > 2000 then
    raise exception 'invalid add-on request payload' using errcode='22023';
  end if;

  select tm.tenant_id into v_tenant_id
  from commercial.tenant_memberships tm
  join commercial.business_tenants bt on bt.id=tm.tenant_id
  where tm.tenant_id=p_tenant_id and tm.user_id=auth.uid()
    and tm.member_role in ('owner','admin')
    and tm.membership_status='active'
    and bt.status='active'
  order by tm.activated_at desc nulls last
  limit 1;
  if v_tenant_id is null then
    raise exception 'active tenant owner or admin membership required' using errcode='42501';
  end if;

  select p.product_kind,p.lifecycle_status into v_product_kind,v_lifecycle
  from commercial.products p where p.id=p_product_id;
  if not found or v_product_kind <> 'module' or v_lifecycle not in ('in_development','pilot','available') then
    raise exception 'add-on is not requestable' using errcode='22023';
  end if;

  if p_requested_plan_id is not null and not exists (
    select 1 from commercial.product_plans pp
    where pp.id=p_requested_plan_id and pp.product_id=p_product_id and pp.is_active=true
  ) then
    raise exception 'requested plan is not active for this add-on' using errcode='22023';
  end if;

  if exists (
    select 1 from commercial.tenant_licenses l
    where l.tenant_id=v_tenant_id and l.product_id=p_product_id
      and l.status in ('trialing','active','grace')
      and (l.starts_at is null or l.starts_at<=now())
      and (l.ends_at is null or l.ends_at>now()
        or (l.status='grace' and l.grace_ends_at>now()))
      and (l.grace_ends_at is null or l.grace_ends_at>now())
  ) then
    raise exception 'add-on already has an effective license' using errcode='23505';
  end if;

  v_hash := md5(jsonb_build_object('tenant_id',p_tenant_id,'product_id',p_product_id,
    'plan_id',p_requested_plan_id,'note',coalesce(p_request_note,''),
    'configuration',coalesce(p_requested_configuration,'{}'::jsonb))::text);

  select * into v_existing from commercial.addon_requests
  where tenant_id=v_tenant_id and requested_by=auth.uid() and idempotency_key=p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception 'idempotency key was already used with a different payload' using errcode='22023';
    end if;
    return v_existing.id;
  end if;

  insert into commercial.addon_requests(
    tenant_id,product_id,requested_plan_id,requested_by,idempotency_key,payload_hash,
    request_note,requested_configuration
  ) values (
    v_tenant_id,p_product_id,p_requested_plan_id,auth.uid(),p_idempotency_key,v_hash,
    coalesce(p_request_note,''),coalesce(p_requested_configuration,'{}'::jsonb)
  )
  on conflict (tenant_id,requested_by,idempotency_key) do nothing
  returning id into v_id;

  -- A concurrent retry can win the unique insert after our first lookup. Re-read
  -- the committed row and compare its canonical payload before returning it.
  if v_id is null then
    select * into v_existing from commercial.addon_requests
    where tenant_id=v_tenant_id and requested_by=auth.uid() and idempotency_key=p_idempotency_key;
    if not found or v_existing.payload_hash<>v_hash then
      raise exception 'idempotency key was already used with a different payload' using errcode='22023';
    end if;
    return v_existing.id;
  end if;

  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values(auth.uid(),'addon_request_submitted','addon_requests',v_id,
    jsonb_build_object('tenant_id',v_tenant_id,'product_id',p_product_id));
  return v_id;
end;
$$;

create or replace function public.commercial_tenant_list_addon_requests(p_tenant_id uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_tenant_id uuid; v_result jsonb;
begin
  if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
  select tm.tenant_id into v_tenant_id
  from commercial.tenant_memberships tm
  where tm.tenant_id=p_tenant_id and tm.user_id=auth.uid() and tm.membership_status='active'
  order by case tm.member_role when 'owner' then 0 when 'admin' then 1 else 2 end,
    tm.activated_at desc nulls last limit 1;
  if v_tenant_id is null then raise exception 'active tenant membership required' using errcode='42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',r.id,'product_id',r.product_id,'product_code',p.code,'product_name',p.name,
    'status',r.status,'request_note',r.request_note,'decision_note',r.decision_note,
    'created_at',r.created_at,'updated_at',r.updated_at,'reviewed_at',r.reviewed_at,
    'activated_at',r.activated_at
  ) order by r.created_at desc),'[]'::jsonb)
  into v_result
  from commercial.addon_requests r join commercial.products p on p.id=r.product_id
  where r.tenant_id=v_tenant_id;
  return v_result;
end;
$$;

create or replace function public.commercial_owner_list_addon_requests(
  p_status text default null, p_limit integer default 50, p_offset integer default 0
) returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_result jsonb;
begin
  if not private.is_platform_admin() then raise exception 'platform owner permission required' using errcode='42501'; end if;
  if p_limit is null or p_limit not between 1 and 100 or p_offset is null or p_offset<0 then
    raise exception 'invalid pagination' using errcode='22023';
  end if;
  if p_status is not null and p_status not in ('submitted','under_review','approved','rejected','needs_information',
      'trial_active','active','complimentary_active','cancel_requested','suspended','expired') then
    raise exception 'invalid request status filter' using errcode='22023';
  end if;
  select coalesce(jsonb_agg(x.item order by x.created_at desc),'[]'::jsonb) into v_result
  from (
    select r.created_at,jsonb_build_object(
      'id',r.id,'tenant_id',r.tenant_id,'tenant_name',t.display_name,
      'product_id',r.product_id,'product_code',p.code,'product_name',p.name,
      'requested_plan_id',r.requested_plan_id,'requested_by',r.requested_by,
      'request_note',r.request_note,'requested_configuration',r.requested_configuration,
      'status',r.status,'decision_mode',r.decision_mode,'decision_note',r.decision_note,
      'reviewed_by',r.reviewed_by,'reviewed_at',r.reviewed_at,'created_at',r.created_at
    ) item
    from commercial.addon_requests r
    join commercial.business_tenants t on t.id=r.tenant_id
    join commercial.products p on p.id=r.product_id
    where p_status is null or r.status=p_status
    order by r.created_at desc limit p_limit offset p_offset
  ) x;
  return v_result;
end;
$$;

create or replace function public.commercial_owner_review_addon_request(
  p_request_id uuid, p_decision text, p_decision_mode text default null,
  p_approved_plan_id uuid default null, p_decision_note text default ''
) returns void language plpgsql security definer set search_path = ''
as $$
declare v_request commercial.addon_requests%rowtype; v_plan_product uuid; v_product_lifecycle text;
begin
  if not private.is_platform_admin() then raise exception 'platform owner permission required' using errcode='42501'; end if;
  if p_request_id is null or p_decision is null or p_decision not in ('approved','rejected','needs_information')
     or char_length(coalesce(p_decision_note,''))>2000 then
    raise exception 'invalid add-on review decision' using errcode='22023';
  end if;
  if p_decision='approved' and (p_decision_mode is null or p_decision_mode not in ('paid','trial','complimentary')) then
    raise exception 'approved request requires paid, trial or complimentary mode' using errcode='22023';
  end if;
  if p_decision<>'approved' and (p_decision_mode is not null or p_approved_plan_id is not null) then
    raise exception 'non-approval decision cannot set commercial terms' using errcode='22023';
  end if;
  select * into v_request from commercial.addon_requests where id=p_request_id for update;
  if not found then raise exception 'add-on request not found' using errcode='22023'; end if;
  if v_request.status not in ('submitted','under_review','needs_information') then
    raise exception 'add-on request is not reviewable in its current state' using errcode='22023';
  end if;
  if p_decision='approved' then
    if p_approved_plan_id is null then raise exception 'approved request requires a plan' using errcode='22023'; end if;
    select lifecycle_status into v_product_lifecycle from commercial.products where id=v_request.product_id;
    if v_product_lifecycle not in ('pilot','available') then
      raise exception 'add-on must be in pilot or available lifecycle before approval' using errcode='22023';
    end if;
    select product_id into v_plan_product from commercial.product_plans
    where id=p_approved_plan_id and is_active=true;
    if not found or v_plan_product<>v_request.product_id then
      raise exception 'approved plan must be active and belong to the requested add-on' using errcode='22023';
    end if;
  end if;
  update commercial.addon_requests set status=p_decision,
    decision_mode=case when p_decision='approved' then p_decision_mode else null end,
    approved_plan_id=case when p_decision='approved' then p_approved_plan_id else null end,
    reviewed_by=auth.uid(),reviewed_at=now(),decision_note=coalesce(p_decision_note,''),
    updated_at=now()
  where id=p_request_id;
  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values(auth.uid(),'addon_request_reviewed','addon_requests',p_request_id,
    jsonb_build_object('decision',p_decision,'decision_mode',p_decision_mode,
      'approved_plan_id',p_approved_plan_id,'reason',coalesce(p_decision_note,'')));
end;
$$;

create or replace function public.commercial_owner_activate_addon_request(
  p_request_id uuid, p_license_status text, p_purchased_price numeric,
  p_starts_at timestamptz default now(), p_ends_at timestamptz default null,
  p_grace_ends_at timestamptz default null
) returns uuid language plpgsql security definer set search_path = ''
as $$
declare v_request commercial.addon_requests%rowtype; v_license_id uuid; v_status text;
begin
  if not private.is_platform_admin() then raise exception 'platform owner permission required' using errcode='42501'; end if;
  if p_request_id is null or p_license_status is null or p_license_status not in ('active','trialing')
     or p_purchased_price is null or p_purchased_price<0 then
    raise exception 'invalid add-on activation terms' using errcode='22023';
  end if;
  select * into v_request from commercial.addon_requests where id=p_request_id for update;
  if not found then raise exception 'add-on request not found' using errcode='22023'; end if;
  if v_request.status in ('trial_active','active','complimentary_active') and v_request.activated_license_id is not null then
    return v_request.activated_license_id;
  end if;
  if v_request.status<>'approved' or v_request.approved_plan_id is null then
    raise exception 'only an approved request can be activated' using errcode='22023';
  end if;
  if v_request.decision_mode='trial' and p_license_status<>'trialing' then
    raise exception 'trial approval must create a trial license' using errcode='22023';
  end if;
  if v_request.decision_mode<>'trial' and p_license_status<>'active' then
    raise exception 'paid or complimentary approval must create an active license' using errcode='22023';
  end if;
  if v_request.decision_mode='complimentary' and (p_purchased_price<>0 or p_ends_at is null) then
    raise exception 'complimentary approval requires zero price and a finite end date' using errcode='22023';
  end if;
  if v_request.decision_mode in ('trial','complimentary')
     and (p_ends_at is null or p_ends_at<=coalesce(p_starts_at,now())) then
    raise exception 'trial or complimentary approval requires a future finite end date' using errcode='22023';
  end if;
  perform 1 from commercial.business_tenants where id=v_request.tenant_id for update;
  if not found then raise exception 'tenant no longer exists' using errcode='22023'; end if;
  if exists (
    select 1 from commercial.tenant_licenses l
    where l.tenant_id=v_request.tenant_id and l.product_id=v_request.product_id
      and l.status in ('trialing','active','grace')
      and (l.starts_at is null or l.starts_at<=now())
      and (l.ends_at is null or l.ends_at>now()
        or (l.status='grace' and l.grace_ends_at>now()))
      and (l.grace_ends_at is null or l.grace_ends_at>now())
  ) then raise exception 'add-on already has an effective license' using errcode='23505'; end if;
  v_license_id:=public.commercial_owner_issue_license(
    v_request.tenant_id,v_request.product_id,v_request.approved_plan_id,
    p_purchased_price,p_license_status,p_starts_at,p_ends_at,p_grace_ends_at
  );
  v_status:=case when v_request.decision_mode='trial' then 'trial_active'
    when v_request.decision_mode='complimentary' then 'complimentary_active' else 'active' end;
  update commercial.addon_requests set status=v_status,activated_license_id=v_license_id,
    activated_at=now(),updated_at=now() where id=p_request_id;
  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values(auth.uid(),'addon_request_activated','addon_requests',p_request_id,
    jsonb_build_object('license_id',v_license_id,'license_status',p_license_status,
      'decision_mode',v_request.decision_mode,'purchased_price',p_purchased_price));
  return v_license_id;
end;
$$;

revoke all on function public.commercial_tenant_list_addon_catalog(uuid) from public,anon,authenticated;\ngrant execute on function public.commercial_tenant_list_addon_catalog(uuid) to authenticated;\nrevoke all on function public.commercial_tenant_list_addon_catalog(uuid) from public,anon,authenticated;
grant execute on function public.commercial_tenant_list_addon_catalog(uuid) to authenticated;
revoke all on function public.commercial_tenant_submit_addon_request(uuid,uuid,uuid,uuid,text,jsonb) from public,anon,authenticated;
revoke all on function public.commercial_tenant_list_addon_requests(uuid) from public,anon,authenticated;
revoke all on function public.commercial_owner_list_addon_requests(text,integer,integer) from public,anon,authenticated;
revoke all on function public.commercial_owner_review_addon_request(uuid,text,text,uuid,text) from public,anon,authenticated;
revoke all on function public.commercial_owner_activate_addon_request(uuid,text,numeric,timestamptz,timestamptz,timestamptz) from public,anon,authenticated;
grant execute on function public.commercial_tenant_submit_addon_request(uuid,uuid,uuid,uuid,text,jsonb) to authenticated;
grant execute on function public.commercial_tenant_list_addon_requests(uuid) to authenticated;
grant execute on function public.commercial_owner_list_addon_requests(text,integer,integer) to authenticated;
grant execute on function public.commercial_owner_review_addon_request(uuid,text,text,uuid,text) to authenticated;
grant execute on function public.commercial_owner_activate_addon_request(uuid,text,numeric,timestamptz,timestamptz,timestamptz) to authenticated;

commit;),
  request_note text not null default '' check (char_length(request_note) <= 2000),
  requested_configuration jsonb not null default '{}'::jsonb
    check (jsonb_typeof(requested_configuration) = 'object'),
  status text not null default 'submitted'
    check (status in ('submitted','under_review','approved','rejected','needs_information',
      'trial_active','active','complimentary_active','cancel_requested','suspended','expired')),
  decision_mode text check (decision_mode is null or decision_mode in ('paid','trial','complimentary')),
  reviewed_by uuid references auth.users(id) on delete restrict,
  reviewed_at timestamptz,
  decision_note text not null default '' check (char_length(decision_note) <= 2000),
  approved_plan_id uuid references commercial.product_plans(id) on delete restrict,
  activated_license_id uuid references commercial.tenant_licenses(id) on delete restrict,
  activated_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, requested_by, idempotency_key),
  check ((status in ('approved','trial_active','active','complimentary_active')
      and decision_mode is not null and reviewed_by is not null and reviewed_at is not null)
    or status not in ('approved','trial_active','active','complimentary_active')),
  check ((status in ('trial_active','active','complimentary_active') and activated_license_id is not null)
    or status not in ('trial_active','active','complimentary_active'))
);

create index if not exists commercial_addon_requests_tenant_history_idx
  on commercial.addon_requests(tenant_id, created_at desc);
create index if not exists commercial_addon_requests_review_queue_idx
  on commercial.addon_requests(status, created_at)
  where status in ('submitted','under_review','approved');
create unique index if not exists commercial_addon_requests_one_open_product_idx
  on commercial.addon_requests(tenant_id, product_id)
  where status in ('submitted','under_review','approved');

alter table commercial.addon_requests enable row level security;
revoke all on commercial.addon_requests from public, anon, authenticated;
revoke all on schema commercial from anon, authenticated;
revoke all on all tables in schema commercial from anon, authenticated;

create or replace function public.commercial_tenant_list_addon_catalog(p_tenant_id uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $catalog$
declare v_result jsonb;
begin
  if auth.uid() is null or p_tenant_id is null or not exists (
    select 1 from commercial.tenant_memberships tm
    join commercial.business_tenants bt on bt.id=tm.tenant_id
    where tm.tenant_id=p_tenant_id and tm.user_id=auth.uid()
      and tm.membership_status='active' and bt.status='active'
  ) then
    raise exception 'active tenant membership required' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'product_id',p.id,'code',p.code,'name',p.name,'description',p.description,
    'lifecycle_status',p.lifecycle_status,
    'can_request',p.lifecycle_status in ('in_development','pilot','available'),
    'plans',coalesce((
      select jsonb_agg(jsonb_build_object(
        'plan_id',pp.id,'code',pp.code,'name',pp.name,'price',pp.price,
        'currency',pp.currency,'billing_period',pp.billing_period,
        'terms',pp.terms_snapshot
      ) order by pp.price)
      from commercial.product_plans pp
      where pp.product_id=p.id and pp.is_active=true
    ),'[]'::jsonb)
  ) order by p.name),'[]'::jsonb) into v_result
  from commercial.products p
  where p.product_kind='module' and left(p.code,5)='menu_'
    and p.lifecycle_status in ('in_development','pilot','available');
  return v_result;
end;
$catalog$;

create or replace function public.commercial_tenant_submit_addon_request(
  p_tenant_id uuid,
  p_product_id uuid,
  p_idempotency_key uuid,
  p_requested_plan_id uuid default null,
  p_request_note text default '',
  p_requested_configuration jsonb default '{}'::jsonb
) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_tenant_id uuid;
  v_product_kind text;
  v_lifecycle text;
  v_hash text;
  v_existing commercial.addon_requests%rowtype;
  v_id uuid;
begin
  if auth.uid() is null then
    raise exception 'authentication required' using errcode='42501';
  end if;
  if p_tenant_id is null or p_product_id is null or p_idempotency_key is null
     or jsonb_typeof(coalesce(p_requested_configuration,'{}'::jsonb)) <> 'object'
     or char_length(coalesce(p_request_note,'')) > 2000 then
    raise exception 'invalid add-on request payload' using errcode='22023';
  end if;

  select tm.tenant_id into v_tenant_id
  from commercial.tenant_memberships tm
  join commercial.business_tenants bt on bt.id=tm.tenant_id
  where tm.tenant_id=p_tenant_id and tm.user_id=auth.uid()
    and tm.member_role in ('owner','admin')
    and tm.membership_status='active'
    and bt.status='active'
  order by tm.activated_at desc nulls last
  limit 1;
  if v_tenant_id is null then
    raise exception 'active tenant owner or admin membership required' using errcode='42501';
  end if;

  select p.product_kind,p.lifecycle_status into v_product_kind,v_lifecycle
  from commercial.products p where p.id=p_product_id;
  if not found or v_product_kind <> 'module' or v_lifecycle not in ('in_development','pilot','available') then
    raise exception 'add-on is not requestable' using errcode='22023';
  end if;

  if p_requested_plan_id is not null and not exists (
    select 1 from commercial.product_plans pp
    where pp.id=p_requested_plan_id and pp.product_id=p_product_id and pp.is_active=true
  ) then
    raise exception 'requested plan is not active for this add-on' using errcode='22023';
  end if;

  if exists (
    select 1 from commercial.tenant_licenses l
    where l.tenant_id=v_tenant_id and l.product_id=p_product_id
      and l.status in ('trialing','active','grace')
      and (l.starts_at is null or l.starts_at<=now())
      and (l.ends_at is null or l.ends_at>now()
        or (l.status='grace' and l.grace_ends_at>now()))
      and (l.grace_ends_at is null or l.grace_ends_at>now())
  ) then
    raise exception 'add-on already has an effective license' using errcode='23505';
  end if;

  v_hash := md5(jsonb_build_object('tenant_id',p_tenant_id,'product_id',p_product_id,
    'plan_id',p_requested_plan_id,'note',coalesce(p_request_note,''),
    'configuration',coalesce(p_requested_configuration,'{}'::jsonb))::text);

  select * into v_existing from commercial.addon_requests
  where tenant_id=v_tenant_id and requested_by=auth.uid() and idempotency_key=p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception 'idempotency key was already used with a different payload' using errcode='22023';
    end if;
    return v_existing.id;
  end if;

  insert into commercial.addon_requests(
    tenant_id,product_id,requested_plan_id,requested_by,idempotency_key,payload_hash,
    request_note,requested_configuration
  ) values (
    v_tenant_id,p_product_id,p_requested_plan_id,auth.uid(),p_idempotency_key,v_hash,
    coalesce(p_request_note,''),coalesce(p_requested_configuration,'{}'::jsonb)
  )
  on conflict (tenant_id,requested_by,idempotency_key) do nothing
  returning id into v_id;

  -- A concurrent retry can win the unique insert after our first lookup. Re-read
  -- the committed row and compare its canonical payload before returning it.
  if v_id is null then
    select * into v_existing from commercial.addon_requests
    where tenant_id=v_tenant_id and requested_by=auth.uid() and idempotency_key=p_idempotency_key;
    if not found or v_existing.payload_hash<>v_hash then
      raise exception 'idempotency key was already used with a different payload' using errcode='22023';
    end if;
    return v_existing.id;
  end if;

  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values(auth.uid(),'addon_request_submitted','addon_requests',v_id,
    jsonb_build_object('tenant_id',v_tenant_id,'product_id',p_product_id));
  return v_id;
end;
$$;

create or replace function public.commercial_tenant_list_addon_requests(p_tenant_id uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_tenant_id uuid; v_result jsonb;
begin
  if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
  select tm.tenant_id into v_tenant_id
  from commercial.tenant_memberships tm
  where tm.tenant_id=p_tenant_id and tm.user_id=auth.uid() and tm.membership_status='active'
  order by case tm.member_role when 'owner' then 0 when 'admin' then 1 else 2 end,
    tm.activated_at desc nulls last limit 1;
  if v_tenant_id is null then raise exception 'active tenant membership required' using errcode='42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',r.id,'product_id',r.product_id,'product_code',p.code,'product_name',p.name,
    'status',r.status,'request_note',r.request_note,'decision_note',r.decision_note,
    'created_at',r.created_at,'updated_at',r.updated_at,'reviewed_at',r.reviewed_at,
    'activated_at',r.activated_at
  ) order by r.created_at desc),'[]'::jsonb)
  into v_result
  from commercial.addon_requests r join commercial.products p on p.id=r.product_id
  where r.tenant_id=v_tenant_id;
  return v_result;
end;
$$;

create or replace function public.commercial_owner_list_addon_requests(
  p_status text default null, p_limit integer default 50, p_offset integer default 0
) returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_result jsonb;
begin
  if not private.is_platform_admin() then raise exception 'platform owner permission required' using errcode='42501'; end if;
  if p_limit is null or p_limit not between 1 and 100 or p_offset is null or p_offset<0 then
    raise exception 'invalid pagination' using errcode='22023';
  end if;
  if p_status is not null and p_status not in ('submitted','under_review','approved','rejected','needs_information',
      'trial_active','active','complimentary_active','cancel_requested','suspended','expired') then
    raise exception 'invalid request status filter' using errcode='22023';
  end if;
  select coalesce(jsonb_agg(x.item order by x.created_at desc),'[]'::jsonb) into v_result
  from (
    select r.created_at,jsonb_build_object(
      'id',r.id,'tenant_id',r.tenant_id,'tenant_name',t.display_name,
      'product_id',r.product_id,'product_code',p.code,'product_name',p.name,
      'requested_plan_id',r.requested_plan_id,'requested_by',r.requested_by,
      'request_note',r.request_note,'requested_configuration',r.requested_configuration,
      'status',r.status,'decision_mode',r.decision_mode,'decision_note',r.decision_note,
      'reviewed_by',r.reviewed_by,'reviewed_at',r.reviewed_at,'created_at',r.created_at
    ) item
    from commercial.addon_requests r
    join commercial.business_tenants t on t.id=r.tenant_id
    join commercial.products p on p.id=r.product_id
    where p_status is null or r.status=p_status
    order by r.created_at desc limit p_limit offset p_offset
  ) x;
  return v_result;
end;
$$;

create or replace function public.commercial_owner_review_addon_request(
  p_request_id uuid, p_decision text, p_decision_mode text default null,
  p_approved_plan_id uuid default null, p_decision_note text default ''
) returns void language plpgsql security definer set search_path = ''
as $$
declare v_request commercial.addon_requests%rowtype; v_plan_product uuid; v_product_lifecycle text;
begin
  if not private.is_platform_admin() then raise exception 'platform owner permission required' using errcode='42501'; end if;
  if p_request_id is null or p_decision is null or p_decision not in ('approved','rejected','needs_information')
     or char_length(coalesce(p_decision_note,''))>2000 then
    raise exception 'invalid add-on review decision' using errcode='22023';
  end if;
  if p_decision='approved' and (p_decision_mode is null or p_decision_mode not in ('paid','trial','complimentary')) then
    raise exception 'approved request requires paid, trial or complimentary mode' using errcode='22023';
  end if;
  if p_decision<>'approved' and (p_decision_mode is not null or p_approved_plan_id is not null) then
    raise exception 'non-approval decision cannot set commercial terms' using errcode='22023';
  end if;
  select * into v_request from commercial.addon_requests where id=p_request_id for update;
  if not found then raise exception 'add-on request not found' using errcode='22023'; end if;
  if v_request.status not in ('submitted','under_review','needs_information') then
    raise exception 'add-on request is not reviewable in its current state' using errcode='22023';
  end if;
  if p_decision='approved' then
    if p_approved_plan_id is null then raise exception 'approved request requires a plan' using errcode='22023'; end if;
    select lifecycle_status into v_product_lifecycle from commercial.products where id=v_request.product_id;
    if v_product_lifecycle not in ('pilot','available') then
      raise exception 'add-on must be in pilot or available lifecycle before approval' using errcode='22023';
    end if;
    select product_id into v_plan_product from commercial.product_plans
    where id=p_approved_plan_id and is_active=true;
    if not found or v_plan_product<>v_request.product_id then
      raise exception 'approved plan must be active and belong to the requested add-on' using errcode='22023';
    end if;
  end if;
  update commercial.addon_requests set status=p_decision,
    decision_mode=case when p_decision='approved' then p_decision_mode else null end,
    approved_plan_id=case when p_decision='approved' then p_approved_plan_id else null end,
    reviewed_by=auth.uid(),reviewed_at=now(),decision_note=coalesce(p_decision_note,''),
    updated_at=now()
  where id=p_request_id;
  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values(auth.uid(),'addon_request_reviewed','addon_requests',p_request_id,
    jsonb_build_object('decision',p_decision,'decision_mode',p_decision_mode,
      'approved_plan_id',p_approved_plan_id,'reason',coalesce(p_decision_note,'')));
end;
$$;

create or replace function public.commercial_owner_activate_addon_request(
  p_request_id uuid, p_license_status text, p_purchased_price numeric,
  p_starts_at timestamptz default now(), p_ends_at timestamptz default null,
  p_grace_ends_at timestamptz default null
) returns uuid language plpgsql security definer set search_path = ''
as $$
declare v_request commercial.addon_requests%rowtype; v_license_id uuid; v_status text;
begin
  if not private.is_platform_admin() then raise exception 'platform owner permission required' using errcode='42501'; end if;
  if p_request_id is null or p_license_status is null or p_license_status not in ('active','trialing')
     or p_purchased_price is null or p_purchased_price<0 then
    raise exception 'invalid add-on activation terms' using errcode='22023';
  end if;
  select * into v_request from commercial.addon_requests where id=p_request_id for update;
  if not found then raise exception 'add-on request not found' using errcode='22023'; end if;
  if v_request.status in ('trial_active','active','complimentary_active') and v_request.activated_license_id is not null then
    return v_request.activated_license_id;
  end if;
  if v_request.status<>'approved' or v_request.approved_plan_id is null then
    raise exception 'only an approved request can be activated' using errcode='22023';
  end if;
  if v_request.decision_mode='trial' and p_license_status<>'trialing' then
    raise exception 'trial approval must create a trial license' using errcode='22023';
  end if;
  if v_request.decision_mode<>'trial' and p_license_status<>'active' then
    raise exception 'paid or complimentary approval must create an active license' using errcode='22023';
  end if;
  if v_request.decision_mode='complimentary' and (p_purchased_price<>0 or p_ends_at is null) then
    raise exception 'complimentary approval requires zero price and a finite end date' using errcode='22023';
  end if;
  if v_request.decision_mode in ('trial','complimentary')
     and (p_ends_at is null or p_ends_at<=coalesce(p_starts_at,now())) then
    raise exception 'trial or complimentary approval requires a future finite end date' using errcode='22023';
  end if;
  perform 1 from commercial.business_tenants where id=v_request.tenant_id for update;
  if not found then raise exception 'tenant no longer exists' using errcode='22023'; end if;
  if exists (
    select 1 from commercial.tenant_licenses l
    where l.tenant_id=v_request.tenant_id and l.product_id=v_request.product_id
      and l.status in ('trialing','active','grace')
      and (l.starts_at is null or l.starts_at<=now())
      and (l.ends_at is null or l.ends_at>now()
        or (l.status='grace' and l.grace_ends_at>now()))
      and (l.grace_ends_at is null or l.grace_ends_at>now())
  ) then raise exception 'add-on already has an effective license' using errcode='23505'; end if;
  v_license_id:=public.commercial_owner_issue_license(
    v_request.tenant_id,v_request.product_id,v_request.approved_plan_id,
    p_purchased_price,p_license_status,p_starts_at,p_ends_at,p_grace_ends_at
  );
  v_status:=case when v_request.decision_mode='trial' then 'trial_active'
    when v_request.decision_mode='complimentary' then 'complimentary_active' else 'active' end;
  update commercial.addon_requests set status=v_status,activated_license_id=v_license_id,
    activated_at=now(),updated_at=now() where id=p_request_id;
  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values(auth.uid(),'addon_request_activated','addon_requests',p_request_id,
    jsonb_build_object('license_id',v_license_id,'license_status',p_license_status,
      'decision_mode',v_request.decision_mode,'purchased_price',p_purchased_price));
  return v_license_id;
end;
$$;

revoke all on function public.commercial_tenant_list_addon_catalog(uuid) from public,anon,authenticated;\ngrant execute on function public.commercial_tenant_list_addon_catalog(uuid) to authenticated;\nrevoke all on function public.commercial_tenant_list_addon_catalog(uuid) from public,anon,authenticated;
grant execute on function public.commercial_tenant_list_addon_catalog(uuid) to authenticated;
revoke all on function public.commercial_tenant_submit_addon_request(uuid,uuid,uuid,uuid,text,jsonb) from public,anon,authenticated;
revoke all on function public.commercial_tenant_list_addon_requests(uuid) from public,anon,authenticated;
revoke all on function public.commercial_owner_list_addon_requests(text,integer,integer) from public,anon,authenticated;
revoke all on function public.commercial_owner_review_addon_request(uuid,text,text,uuid,text) from public,anon,authenticated;
revoke all on function public.commercial_owner_activate_addon_request(uuid,text,numeric,timestamptz,timestamptz,timestamptz) from public,anon,authenticated;
grant execute on function public.commercial_tenant_submit_addon_request(uuid,uuid,uuid,uuid,text,jsonb) to authenticated;
grant execute on function public.commercial_tenant_list_addon_requests(uuid) to authenticated;
grant execute on function public.commercial_owner_list_addon_requests(text,integer,integer) to authenticated;
grant execute on function public.commercial_owner_review_addon_request(uuid,text,text,uuid,text) to authenticated;
grant execute on function public.commercial_owner_activate_addon_request(uuid,text,numeric,timestamptz,timestamptz,timestamptz) to authenticated;

commit;