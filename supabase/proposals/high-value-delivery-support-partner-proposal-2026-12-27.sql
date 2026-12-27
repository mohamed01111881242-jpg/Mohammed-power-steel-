-- PROPOSAL ONLY. Apply after atomic-v3 quote snapshots and unified support.
-- No production changes. Amounts are derived from server-created item/fee snapshots.
-- The original delivery assignment remains the primary courier's responsibility.

create table if not exists public.restaurant_high_value_delivery_policies (
  restaurant_organization_id uuid primary key references public.organizations(id) on delete cascade,
  enabled boolean not null default false,
  threshold_piasters bigint not null check (threshold_piasters between 100 and 1000000000),
  policy_version integer not null default 1 check (policy_version > 0),
  updated_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.restaurant_high_value_delivery_policies enable row level security;
revoke all on public.restaurant_high_value_delivery_policies from public,anon,authenticated;
grant select on public.restaurant_high_value_delivery_policies to service_role;

create table if not exists public.high_value_delivery_partner_support_requests (
  id uuid primary key default gen_random_uuid(),
  delivery_request_id uuid not null references public.service_requests(id) on delete cascade,
  food_order_request_id uuid not null references public.service_requests(id) on delete cascade,
  restaurant_organization_id uuid not null references public.organizations(id) on delete restrict,
  primary_delivery_organization_id uuid references public.organizations(id) on delete restrict,
  requester_courier_user_id uuid not null references auth.users(id) on delete restrict,
  support_case_id uuid not null unique references public.support_cases(id) on delete restrict,
  order_total_piasters bigint not null check (order_total_piasters > 0),
  threshold_piasters bigint not null check (threshold_piasters > 0),
  policy_version integer not null check (policy_version > 0),
  reason text not null check (char_length(trim(reason)) between 10 and 1500),
  status text not null default 'submitted'
    check (status in ('submitted','in_review','fulfilled','rejected','cancelled')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  reviewed_by uuid references auth.users(id) on delete set null,
  reviewed_at timestamptz,
  review_note text
);
create unique index if not exists high_value_delivery_partner_one_active_request_idx
  on public.high_value_delivery_partner_support_requests(delivery_request_id)
  where status in ('submitted','in_review');
create index if not exists high_value_delivery_partner_support_queue_idx
  on public.high_value_delivery_partner_support_requests(status,created_at desc);
alter table public.high_value_delivery_partner_support_requests enable row level security;
revoke all on public.high_value_delivery_partner_support_requests from public,anon,authenticated;
grant select on public.high_value_delivery_partner_support_requests to service_role;

-- A second, assisting courier. This never replaces the primary company/courier.
create table if not exists public.high_value_delivery_partner_assignments (
  id uuid primary key default gen_random_uuid(),
  support_request_id uuid not null references public.high_value_delivery_partner_support_requests(id) on delete restrict,
  delivery_request_id uuid not null references public.service_requests(id) on delete cascade,
  partner_organization_id uuid not null references public.organizations(id) on delete restrict,
  partner_courier_user_id uuid not null references auth.users(id) on delete restrict,
  assigned_by uuid not null references auth.users(id) on delete restrict,
  status text not null default 'offered'
    check (status in ('offered','accepted','declined','completed','cancelled')),
  assigned_at timestamptz not null default now(),
  responded_at timestamptz,
  completed_at timestamptz,
  support_note text,
  unique(support_request_id,partner_courier_user_id)
);
create unique index if not exists high_value_delivery_one_active_partner_idx
  on public.high_value_delivery_partner_assignments(delivery_request_id)
  where status in ('offered','accepted');
create index if not exists high_value_delivery_partner_courier_queue_idx
  on public.high_value_delivery_partner_assignments(partner_courier_user_id,status,assigned_at desc);
alter table public.high_value_delivery_partner_assignments enable row level security;
revoke all on public.high_value_delivery_partner_assignments from public,anon,authenticated;
grant select on public.high_value_delivery_partner_assignments to service_role;

create table if not exists public.high_value_delivery_partner_events (
  id uuid primary key default gen_random_uuid(),
  assignment_id uuid not null references public.high_value_delivery_partner_assignments(id) on delete cascade,
  actor_user_id uuid references auth.users(id) on delete set null,
  event_type text not null check (event_type in ('offered','accepted','declined','completed','cancelled','reassigned')),
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
alter table public.high_value_delivery_partner_events enable row level security;
revoke all on public.high_value_delivery_partner_events from public,anon,authenticated;
grant select on public.high_value_delivery_partner_events to service_role;

create or replace function public.save_restaurant_high_value_delivery_policy(
  p_restaurant_organization_id uuid,p_enabled boolean,p_threshold_piasters bigint
) returns integer
language plpgsql security definer set search_path=''
as $function$
declare v_version integer;
begin
  if (select auth.uid()) is null
     or not (private.is_platform_admin()
       or private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])) then
    raise exception 'Restaurant manager or platform owner permission required' using errcode='42501';
  end if;
  if p_enabled is null or p_threshold_piasters is null
     or p_threshold_piasters not between 100 and 1000000000 then
    raise exception 'A valid high-value threshold in piastres is required' using errcode='22023';
  end if;
  if not exists(select 1 from public.organizations
    where id=p_restaurant_organization_id and account_type='restaurant') then
    raise exception 'Restaurant organization not found' using errcode='22023';
  end if;
  insert into public.restaurant_high_value_delivery_policies(
    restaurant_organization_id,enabled,threshold_piasters,policy_version,updated_by
  ) values(p_restaurant_organization_id,p_enabled,p_threshold_piasters,1,(select auth.uid()))
  on conflict(restaurant_organization_id) do update set
    enabled=excluded.enabled,threshold_piasters=excluded.threshold_piasters,
    policy_version=public.restaurant_high_value_delivery_policies.policy_version+1,
    updated_by=(select auth.uid()),updated_at=now()
  returning policy_version into v_version;
  return v_version;
end;
$function$;
revoke all on function public.save_restaurant_high_value_delivery_policy(uuid,boolean,bigint) from public,anon;
grant execute on function public.save_restaurant_high_value_delivery_policy(uuid,boolean,bigint) to authenticated;

create or replace function public.request_high_value_delivery_partner_support(
  p_delivery_request_id uuid,p_reason text
) returns uuid
language plpgsql security definer set search_path=''
as $function$
declare
  v_user uuid := (select auth.uid());
  v_delivery public.service_requests%rowtype;
  v_food public.service_requests%rowtype;
  v_dispatch public.restaurant_external_delivery_dispatch%rowtype;
  v_primary_org uuid;
  v_restaurant_org uuid;
  v_policy public.restaurant_high_value_delivery_policies%rowtype;
  v_food_total_piasters bigint;
  v_delivery_fee_piasters bigint;
  v_order_total_piasters bigint;
  v_case_id uuid;
  v_existing_id uuid;
  v_message text;
  v_request_id uuid;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if char_length(trim(coalesce(p_reason,''))) not between 10 and 1500 then
    raise exception 'اشرح سبب طلب المندوب الشريك في 10 إلى 1500 حرف' using errcode='22023';
  end if;

  select * into v_delivery from public.service_requests
  where id=p_delivery_request_id and request_type='delivery' for update;
  if v_delivery.id is null or v_delivery.parent_request_id is null then
    raise exception 'طلب التوصيل المرتبط بطلب طعام غير موجود' using errcode='22023';
  end if;
  select * into v_food from public.service_requests
  where id=v_delivery.parent_request_id and request_type='food_order' for share;
  if v_food.id is null then raise exception 'الطلب الأصلي غير موجود' using errcode='22023'; end if;

  select * into v_dispatch from public.restaurant_external_delivery_dispatch
  where delivery_request_id=p_delivery_request_id and status='accepted' for share;
  if v_dispatch.id is not null then
    if not exists(
      select 1 from public.memberships m
      join public.delivery_courier_profiles cp
        on cp.organization_id=m.organization_id and cp.courier_user_id=m.user_id
      where m.organization_id=v_dispatch.delivery_organization_id
        and m.user_id=v_user and m.member_role='staff' and cp.company_status='active'
    ) then
      raise exception 'طلب المساندة متاح للمندوب الأساسي المسند للشركة فقط' using errcode='42501';
    end if;
    v_primary_org:=v_dispatch.delivery_organization_id;
    v_restaurant_org:=v_dispatch.restaurant_organization_id;
  else
    -- Also support the free Maaref courier lane; the primary remains that courier.
    if not exists(
      select 1 from public.platform_delivery_assignments a
      where a.delivery_request_id=p_delivery_request_id
        and a.courier_user_id=v_user
        and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')
    ) then
      raise exception 'طلب المساندة متاح للمندوب الأساسي النشط فقط' using errcode='42501';
    end if;
    v_primary_org:=null;
    v_restaurant_org:=v_delivery.organization_id;
  end if;

  if not exists(select 1 from public.organizations
    where id=v_restaurant_org and account_type='restaurant') then
    raise exception 'جهة المطعم المرتبطة بالتوصيل غير صحيحة';
  end if;
  select * into v_policy from public.restaurant_high_value_delivery_policies
  where restaurant_organization_id=v_restaurant_org for share;
  if v_policy.restaurant_organization_id is null or not v_policy.enabled then
    raise exception 'ميزة الطلبات عالية القيمة غير مفعلة لهذا المطعم' using errcode='55000';
  end if;

  select coalesce(round(sum(i.line_total_egp)*100),0)::bigint
    into v_food_total_piasters
  from public.restaurant_order_items i
  where i.request_id=v_food.id
    and i.restaurant_organization_id=v_restaurant_org;
  select s.delivery_fee_piasters into v_delivery_fee_piasters
  from public.restaurant_order_delivery_fee_snapshots s
  where s.request_id=v_food.id
    and s.restaurant_organization_id=v_restaurant_org;
  if v_food_total_piasters<=0 or v_delivery_fee_piasters is null then
    raise exception 'لا يوجد إجمالي موثوق مكتمل لهذا الطلب' using errcode='55000';
  end if;
  v_order_total_piasters:=v_food_total_piasters+v_delivery_fee_piasters;
  if v_order_total_piasters<v_policy.threshold_piasters then
    raise exception 'هذا الطلب لا يصل إلى حد الطلبات عالية القيمة' using errcode='22023';
  end if;

  select id into v_existing_id from public.high_value_delivery_partner_support_requests
  where delivery_request_id=p_delivery_request_id and status in ('submitted','in_review')
  for update;
  if v_existing_id is not null then return v_existing_id; end if;

  v_message:='طلب مساندة لطلب توصيل عالي القيمة.'||E'\n'
    ||'رقم طلب التوصيل: '||p_delivery_request_id::text||E'\n'
    ||'إجمالي الطعام والتوصيل المحسوب من الخادم: '||v_order_total_piasters::text||' قرش.'||E'\n'
    ||'حد الطلب عالي القيمة: '||v_policy.threshold_piasters::text||' قرش.'||E'\n'
    ||'سبب طلب المساندة: '||trim(p_reason);
  v_case_id:=public.create_support_case(
    'courier','high_value_partner','طلب مندوب شريك لطلب عالي القيمة',
    v_message,'delivery_request',p_delivery_request_id,'high'
  );
  insert into public.high_value_delivery_partner_support_requests(
    delivery_request_id,food_order_request_id,restaurant_organization_id,
    primary_delivery_organization_id,requester_courier_user_id,support_case_id,
    order_total_piasters,threshold_piasters,policy_version,reason
  ) values(
    p_delivery_request_id,v_food.id,v_restaurant_org,
    v_primary_org,v_user,v_case_id,
    v_order_total_piasters,v_policy.threshold_piasters,v_policy.policy_version,trim(p_reason)
  ) returning id into v_request_id;
  return v_request_id;
end;
$function$;
revoke all on function public.request_high_value_delivery_partner_support(uuid,text) from public,anon;
grant execute on function public.request_high_value_delivery_partner_support(uuid,text) to authenticated;

-- Only support staff can choose the assisting courier. The selected courier must
-- be an active staff member of a listed delivery company, with an active courier profile.
create or replace function public.support_assign_high_value_delivery_partner(
  p_support_request_id uuid,p_partner_organization_id uuid,p_partner_courier_user_id uuid,p_note text default null
) returns uuid
language plpgsql security definer set search_path=''
as $function$
declare
  v_request public.high_value_delivery_partner_support_requests%rowtype;
  v_assignment_id uuid;
begin
  if (select auth.uid()) is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  select * into v_request from public.high_value_delivery_partner_support_requests
  where id=p_support_request_id for update;
  if v_request.id is null or v_request.status not in ('submitted','in_review') then
    raise exception 'Support request is not available for assignment';
  end if;
  if not (public.admin_check_platform_permission('support.manage') or exists(
    select 1 from public.support_cases sc
    where sc.id=v_request.support_case_id and sc.assigned_to=(select auth.uid())
  )) then
    raise exception 'Only the assigned support agent or a support supervisor can assign a partner' using errcode='42501';
  end if;
  if p_partner_courier_user_id=v_request.requester_courier_user_id then
    raise exception 'The primary requesting courier cannot be selected as the assisting courier';
  end if;
  if not exists(select 1 from public.organizations
    where id=p_partner_organization_id and account_type='delivery_company' and is_listed=true) then
    raise exception 'Selected delivery partner company is unavailable';
  end if;
  if not exists(
    select 1 from public.memberships m
    join public.delivery_courier_profiles cp
      on cp.organization_id=m.organization_id and cp.courier_user_id=m.user_id
    where m.organization_id=p_partner_organization_id
      and m.user_id=p_partner_courier_user_id and m.member_role='staff'
      and cp.company_status='active'
  ) then
    raise exception 'Selected courier is not an active courier of this company';
  end if;
  if exists(select 1 from public.high_value_delivery_partner_assignments
    where delivery_request_id=v_request.delivery_request_id and status in ('offered','accepted')) then
    raise exception 'An assisting courier is already assigned to this delivery';
  end if;

  insert into public.high_value_delivery_partner_assignments(
    support_request_id,delivery_request_id,partner_organization_id,
    partner_courier_user_id,assigned_by,support_note
  ) values(
    v_request.id,v_request.delivery_request_id,p_partner_organization_id,
    p_partner_courier_user_id,(select auth.uid()),left(nullif(trim(p_note),''),1000)
  ) returning id into v_assignment_id;

  update public.high_value_delivery_partner_support_requests
  set status='in_review',reviewed_by=(select auth.uid()),reviewed_at=now(),
      review_note=left(nullif(trim(p_note),''),1000),updated_at=now()
  where id=v_request.id;
  insert into public.high_value_delivery_partner_events(assignment_id,actor_user_id,event_type,details)
  values(v_assignment_id,(select auth.uid()),'offered',
    jsonb_build_object('support_request_id',v_request.id,'partner_organization_id',p_partner_organization_id));
  perform private.queue_maaref_notification(
    p_partner_courier_user_id,'high-value-partner-offer:'||v_assignment_id::text,
    'delivery','طلب مساندة لتوصيل عالي القيمة',
    'الدعم يطلب مشاركتك كمندوب شريك في طلب توصيل عالي القيمة. افتح مهام المساندة للرد.',
    'courier.html',jsonb_build_object('assignment_id',v_assignment_id,'delivery_request_id',v_request.delivery_request_id)
  );
  perform private.queue_maaref_notification(
    v_request.requester_courier_user_id,'high-value-partner-assigned:'||v_assignment_id::text,
    'delivery','تم ترشيح مندوب شريك لطلبك',
    'أرسل الدعم عرض مساندة إلى مندوب شريك. ستظل أنت المندوب الأساسي والمسؤول عن إتمام الطلب.',
    'courier.html',jsonb_build_object('assignment_id',v_assignment_id,'delivery_request_id',v_request.delivery_request_id)
  );
  return v_assignment_id;
end;
$function$;
revoke all on function public.support_assign_high_value_delivery_partner(uuid,uuid,uuid,text) from public,anon;
grant execute on function public.support_assign_high_value_delivery_partner(uuid,uuid,uuid,text) to authenticated;

create or replace function public.respond_high_value_delivery_partner_offer(
  p_assignment_id uuid,p_decision text
) returns text
language plpgsql security definer set search_path=''
as $function$
declare v_assignment public.high_value_delivery_partner_assignments%rowtype;
begin
  if (select auth.uid()) is null or p_decision not in ('accepted','declined') then
    raise exception 'Invalid partner response' using errcode='42501';
  end if;
  select * into v_assignment from public.high_value_delivery_partner_assignments
  where id=p_assignment_id and partner_courier_user_id=(select auth.uid()) for update;
  if v_assignment.id is null then raise exception 'Partner offer not found' using errcode='42501'; end if;
  if v_assignment.status<>'offered' then return v_assignment.status; end if;
  if p_decision='accepted' and not exists(
    select 1 from public.memberships m
    join public.delivery_courier_profiles cp
      on cp.organization_id=m.organization_id and cp.courier_user_id=m.user_id
    where m.organization_id=v_assignment.partner_organization_id
      and m.user_id=(select auth.uid()) and m.member_role='staff'
      and cp.company_status='active'
  ) then
    raise exception 'Courier membership or active profile is no longer valid' using errcode='42501';
  end if;
  update public.high_value_delivery_partner_assignments
  set status=p_decision,responded_at=now()
  where id=v_assignment.id;
  insert into public.high_value_delivery_partner_events(assignment_id,actor_user_id,event_type)
  values(v_assignment.id,(select auth.uid()),p_decision);
  if p_decision='declined' then
    update public.high_value_delivery_partner_support_requests
    set status='in_review',updated_at=now()
    where id=v_assignment.support_request_id and status='in_review';
  end if;
  perform private.queue_maaref_notification(
    (select requester_courier_user_id from public.high_value_delivery_partner_support_requests where id=v_assignment.support_request_id),
    'high-value-partner-response:'||v_assignment.id::text||':'||p_decision,
    'delivery',case when p_decision='accepted' then 'قبل المندوب الشريك المساندة' else 'اعتذر المندوب الشريك عن المساندة' end,
    case when p_decision='accepted' then 'قبل المندوب الشريك المشاركة في الطلب. ستظل أنت المندوب الأساسي.' else 'اعتذر المندوب المرشح؛ يمكن للدعم اختيار مندوب آخر.' end,
    'courier.html',jsonb_build_object('assignment_id',v_assignment.id,'delivery_request_id',v_assignment.delivery_request_id,'state',p_decision)
  );
  return p_decision;
end;
$function$;
revoke all on function public.respond_high_value_delivery_partner_offer(uuid,text) from public,anon;
grant execute on function public.respond_high_value_delivery_partner_offer(uuid,text) to authenticated;

create or replace function public.list_my_high_value_delivery_partner_offers()
returns table(
  assignment_id uuid,delivery_request_id uuid,partner_organization_id uuid,
  status text,assigned_at timestamptz,support_note text
)
language sql stable security definer set search_path=''
as $function$
  select a.id,a.delivery_request_id,a.partner_organization_id,a.status,a.assigned_at,a.support_note
  from public.high_value_delivery_partner_assignments a
  where a.partner_courier_user_id=(select auth.uid())
  order by a.assigned_at desc limit 50;
$function$;
revoke all on function public.list_my_high_value_delivery_partner_offers() from public,anon;
grant execute on function public.list_my_high_value_delivery_partner_offers() to authenticated;

create or replace function public.get_my_accepted_high_value_delivery_partner_task(p_assignment_id uuid)
returns table(
  delivery_request_id uuid,pickup_address text,pickup_latitude double precision,
  pickup_longitude double precision,dropoff_address text,dropoff_latitude double precision,
  dropoff_longitude double precision,dropoff_city text,ready_at timestamptz
)
language plpgsql stable security definer set search_path=''
as $function$
begin
  return query
  select a.delivery_request_id,pl.pickup_address,pl.pickup_latitude,pl.pickup_longitude,
    h.dropoff_address,h.dropoff_latitude,h.dropoff_longitude,h.dropoff_city,pl.ready_at
  from public.high_value_delivery_partner_assignments a
  join public.delivery_request_pickup_locations pl on pl.delivery_request_id=a.delivery_request_id
  join public.delivery_handoff_details h on h.request_id=a.delivery_request_id
  where a.id=p_assignment_id and a.partner_courier_user_id=(select auth.uid()) and a.status='accepted';
  if not found then raise exception 'Only an accepted partner can view delivery locations' using errcode='42501'; end if;
end;
$function$;
revoke all on function public.get_my_accepted_high_value_delivery_partner_task(uuid) from public,anon;
grant execute on function public.get_my_accepted_high_value_delivery_partner_task(uuid) to authenticated;

create or replace function public.complete_high_value_delivery_partner_assistance(p_assignment_id uuid)
returns boolean
language plpgsql security definer set search_path=''
as $function$
declare v_assignment public.high_value_delivery_partner_assignments%rowtype;
begin
  select * into v_assignment from public.high_value_delivery_partner_assignments
  where id=p_assignment_id and partner_courier_user_id=(select auth.uid()) for update;
  if v_assignment.id is null or v_assignment.status<>'accepted' then
    raise exception 'Accepted partner task not found' using errcode='42501';
  end if;
  update public.high_value_delivery_partner_assignments
  set status='completed',completed_at=now() where id=v_assignment.id;
  update public.high_value_delivery_partner_support_requests
  set status='fulfilled',updated_at=now()
  where id=v_assignment.support_request_id and status='in_review';
  insert into public.high_value_delivery_partner_events(assignment_id,actor_user_id,event_type)
  values(v_assignment.id,(select auth.uid()),'completed');
  return true;
end;
$function$;
revoke all on function public.complete_high_value_delivery_partner_assistance(uuid) from public,anon;
grant execute on function public.complete_high_value_delivery_partner_assistance(uuid) to authenticated;

create or replace function public.list_my_high_value_delivery_partner_support_requests()
returns table(
  request_id uuid,delivery_request_id uuid,support_case_id uuid,status text,
  order_total_piasters bigint,created_at timestamptz,updated_at timestamptz
)
language sql stable security definer set search_path=''
as $function$
  select r.id,r.delivery_request_id,r.support_case_id,r.status,
    r.order_total_piasters,r.created_at,r.updated_at
  from public.high_value_delivery_partner_support_requests r
  where r.requester_courier_user_id=(select auth.uid())
  order by r.created_at desc limit 50;
$function$;
revoke all on function public.list_my_high_value_delivery_partner_support_requests() from public,anon;
grant execute on function public.list_my_high_value_delivery_partner_support_requests() to authenticated;


-- Read-only eligibility endpoint for the primary courier's task card.
create or replace function public.get_my_high_value_delivery_partner_support_status(
  p_delivery_request_id uuid
) returns table(
  eligible boolean,reason text,support_request_id uuid,support_case_id uuid,
  order_total_piasters bigint,threshold_piasters bigint
)
language plpgsql stable security definer set search_path=''
as $function$
declare
  v_delivery public.service_requests%rowtype;
  v_food public.service_requests%rowtype;
  v_dispatch public.restaurant_external_delivery_dispatch%rowtype;
  v_restaurant_org uuid;
  v_policy public.restaurant_high_value_delivery_policies%rowtype;
  v_total bigint;
  v_fee integer;
  v_request uuid;
  v_case uuid;
begin
  if (select auth.uid()) is null then raise exception 'Authentication required' using errcode='42501'; end if;
  select * into v_delivery from public.service_requests
  where id=p_delivery_request_id and request_type='delivery';
  if v_delivery.id is null or v_delivery.parent_request_id is null then
    return query select false,'طلب توصيل غير صالح'::text,null::uuid,null::uuid,null::bigint,null::bigint; return;
  end if;
  select * into v_food from public.service_requests where id=v_delivery.parent_request_id;
  select * into v_dispatch from public.restaurant_external_delivery_dispatch
  where delivery_request_id=p_delivery_request_id and status='accepted';
  if v_dispatch.id is not null then
    if not exists(
      select 1 from public.memberships m
      join public.delivery_courier_profiles cp on cp.organization_id=m.organization_id and cp.courier_user_id=m.user_id
      where m.organization_id=v_dispatch.delivery_organization_id
        and m.user_id=(select auth.uid()) and m.member_role='staff' and cp.company_status='active'
    ) then
      return query select false,'المهمة ليست مسندة إلى عضويتك النشطة'::text,null::uuid,null::uuid,null::bigint,null::bigint; return;
    end if;
    v_restaurant_org:=v_dispatch.restaurant_organization_id;
  else
    if not exists(select 1 from public.platform_delivery_assignments a
      where a.delivery_request_id=p_delivery_request_id and a.courier_user_id=(select auth.uid())
        and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')) then
      return query select false,'المهمة ليست مسندة إليك كمندوب أساسي نشط'::text,null::uuid,null::uuid,null::bigint,null::bigint; return;
    end if;
    v_restaurant_org:=v_delivery.organization_id;
  end if;
  select * into v_policy from public.restaurant_high_value_delivery_policies
  where restaurant_organization_id=v_restaurant_org;
  if v_policy.restaurant_organization_id is null or not v_policy.enabled then
    return query select false,'ميزة الطلبات عالية القيمة غير مفعلة'::text,null::uuid,null::uuid,null::bigint,null::bigint; return;
  end if;
  select coalesce(round(sum(i.line_total_egp)*100),0)::bigint into v_total
  from public.restaurant_order_items i
  where i.request_id=v_food.id and i.restaurant_organization_id=v_restaurant_org;
  select s.delivery_fee_piasters into v_fee from public.restaurant_order_delivery_fee_snapshots s
  where s.request_id=v_food.id and s.restaurant_organization_id=v_restaurant_org;
  if v_total<=0 or v_fee is null then
    return query select false,'لا يوجد إجمالي طلب موثوق'::text,null::uuid,null::uuid,null::bigint,v_policy.threshold_piasters; return;
  end if;
  v_total:=v_total+v_fee;
  select r.id,r.support_case_id into v_request,v_case
  from public.high_value_delivery_partner_support_requests r
  where r.delivery_request_id=p_delivery_request_id and r.status in ('submitted','in_review')
  order by r.created_at desc limit 1;
  return query select v_total>=v_policy.threshold_piasters,
    case when v_total>=v_policy.threshold_piasters then 'مؤهل لطلب مندوب شريك عبر الدعم' else 'قيمة الطلب أقل من الحد المحدد' end,
    v_request,v_case,v_total,v_policy.threshold_piasters;
end;
$function$;
revoke all on function public.get_my_high_value_delivery_partner_support_status(uuid) from public,anon;
grant execute on function public.get_my_high_value_delivery_partner_support_status(uuid) to authenticated;

-- Support case context and eligible second-courier directory. No customer phone is exposed.
create or replace function public.support_get_high_value_delivery_partner_case(p_support_case_id uuid)
returns table(support_request_id uuid,delivery_request_id uuid,status text,order_total_piasters bigint,threshold_piasters bigint,reason text)
language plpgsql stable security definer set search_path=''
as $function$
begin
  if (select auth.uid()) is null then raise exception 'Authentication required' using errcode='42501'; end if;
  return query
  select r.id,r.delivery_request_id,r.status,r.order_total_piasters,r.threshold_piasters,r.reason
  from public.high_value_delivery_partner_support_requests r
  join public.support_cases sc on sc.id=r.support_case_id
  where r.support_case_id=p_support_case_id
    and (public.admin_check_platform_permission('support.manage') or sc.assigned_to=(select auth.uid()));
end;
$function$;
revoke all on function public.support_get_high_value_delivery_partner_case(uuid) from public,anon;
grant execute on function public.support_get_high_value_delivery_partner_case(uuid) to authenticated;

create or replace function public.support_list_high_value_delivery_partner_candidates(p_support_request_id uuid)
returns table(partner_organization_id uuid,company_name text,courier_user_id uuid,courier_name text,vehicle_type text,service_areas text[])
language plpgsql stable security definer set search_path=''
as $function$
declare v_request public.high_value_delivery_partner_support_requests%rowtype;
begin
  select * into v_request from public.high_value_delivery_partner_support_requests where id=p_support_request_id;
  if v_request.id is null or not (
    public.admin_check_platform_permission('support.manage') or exists(
      select 1 from public.support_cases sc where sc.id=v_request.support_case_id and sc.assigned_to=(select auth.uid())
    )
  ) then raise exception 'Assigned support agent or supervisor permission required' using errcode='42501'; end if;
  return query
  select o.id,o.name,m.user_id,coalesce(nullif(cp.display_name,''),pr.full_name,''),cp.vehicle_type,cp.service_areas
  from public.organizations o
  join public.memberships m on m.organization_id=o.id and m.member_role='staff'
  join public.delivery_courier_profiles cp on cp.organization_id=m.organization_id and cp.courier_user_id=m.user_id and cp.company_status='active'
  left join public.profiles pr on pr.id=m.user_id
  where o.account_type='delivery_company' and o.is_listed=true
    and m.user_id<>v_request.requester_courier_user_id
  order by o.is_verified desc,o.name,coalesce(nullif(cp.display_name,''),pr.full_name,'');
end;
$function$;
revoke all on function public.support_list_high_value_delivery_partner_candidates(uuid) from public,anon;
grant execute on function public.support_list_high_value_delivery_partner_candidates(uuid) to authenticated;
