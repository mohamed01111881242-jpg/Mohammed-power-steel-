-- PROPOSAL ONLY. Apply after the restaurant atomic-v3 quote snapshot proposal.
-- High-value requests are classified from server-calculated food totals plus the
-- immutable delivery-fee snapshot. No client-provided amount is trusted.
-- Partner selection/assignment is intentionally a separate support-authorized phase.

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
  primary_delivery_organization_id uuid not null references public.organizations(id) on delete restrict,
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

create or replace function public.admin_save_restaurant_high_value_delivery_policy(
  p_restaurant_organization_id uuid,
  p_enabled boolean,
  p_threshold_piasters bigint
) returns integer
language plpgsql security definer set search_path=''
as $function$
declare v_version integer;
begin
  if (select auth.uid()) is null or not private.is_platform_admin() then
    raise exception 'Platform owner permission required' using errcode='42501';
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
    enabled=excluded.enabled,
    threshold_piasters=excluded.threshold_piasters,
    policy_version=public.restaurant_high_value_delivery_policies.policy_version+1,
    updated_by=(select auth.uid()),updated_at=now()
  returning policy_version into v_version;
  return v_version;
end;
$function$;

revoke all on function public.admin_save_restaurant_high_value_delivery_policy(uuid,boolean,bigint) from public,anon;
grant execute on function public.admin_save_restaurant_high_value_delivery_policy(uuid,boolean,bigint) to authenticated;

create or replace function public.request_high_value_delivery_partner_support(
  p_delivery_request_id uuid,
  p_reason text
) returns uuid
language plpgsql security definer set search_path=''
as $function$
declare
  v_user uuid := (select auth.uid());
  v_delivery public.service_requests%rowtype;
  v_food public.service_requests%rowtype;
  v_dispatch public.restaurant_external_delivery_dispatch%rowtype;
  v_policy public.restaurant_high_value_delivery_policies%rowtype;
  v_food_total_piasters bigint;
  v_delivery_fee_piasters bigint;
  v_order_total_piasters bigint;
  v_case_id uuid;
  v_existing_id uuid;
  v_existing_case uuid;
  v_message text;
  v_request_id uuid;
begin
  if v_user is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  if char_length(trim(coalesce(p_reason,''))) not between 10 and 1500 then
    raise exception 'اشرح سبب طلب المندوب الشريك في 10 إلى 1500 حرف' using errcode='22023';
  end if;

  -- Parent request lock serializes duplicate support requests for the same delivery.
  select * into v_delivery
  from public.service_requests
  where id=p_delivery_request_id and request_type='delivery'
  for update;
  if v_delivery.id is null or v_delivery.parent_request_id is null then
    raise exception 'طلب التوصيل المرتبط بطلب طعام غير موجود' using errcode='22023';
  end if;

  select * into v_food
  from public.service_requests
  where id=v_delivery.parent_request_id and request_type='food_order'
  for share;
  if v_food.id is null then
    raise exception 'الطلب الأصلي غير موجود' using errcode='22023';
  end if;

  select * into v_dispatch
  from public.restaurant_external_delivery_dispatch
  where delivery_request_id=p_delivery_request_id and status='accepted'
  for share;
  if v_dispatch.id is null then
    raise exception 'لا توجد شركة توصيل أساسية مقبولة لهذا الطلب' using errcode='42501';
  end if;

  -- The caller must be an active courier profile and staff member of the
  -- company that currently owns the accepted delivery leg.
  if not exists(
    select 1 from public.memberships m
    join public.delivery_courier_profiles cp
      on cp.organization_id=m.organization_id and cp.courier_user_id=m.user_id
    where m.organization_id=v_dispatch.delivery_organization_id
      and m.user_id=v_user and m.member_role='staff'
      and cp.company_status='active'
  ) then
    raise exception 'طلب المساندة متاح للمندوب المسند لشركة التوصيل فقط' using errcode='42501';
  end if;

  select * into v_policy
  from public.restaurant_high_value_delivery_policies
  where restaurant_organization_id=v_dispatch.restaurant_organization_id
  for share;
  if v_policy.restaurant_organization_id is null or not v_policy.enabled then
    raise exception 'ميزة الطلبات عالية القيمة غير مفعلة لهذا المطعم' using errcode='55000';
  end if;

  select coalesce(round(sum(i.line_total_egp)*100),0)::bigint
    into v_food_total_piasters
  from public.restaurant_order_items i
  where i.request_id=v_food.id
    and i.restaurant_organization_id=v_dispatch.restaurant_organization_id;

  select s.delivery_fee_piasters into v_delivery_fee_piasters
  from public.restaurant_order_delivery_fee_snapshots s
  where s.request_id=v_food.id
    and s.restaurant_organization_id=v_dispatch.restaurant_organization_id;
  if v_delivery_fee_piasters is null then
    raise exception 'لا يوجد سجل موثوق لرسوم التوصيل لهذا الطلب' using errcode='55000';
  end if;

  v_order_total_piasters:=v_food_total_piasters+v_delivery_fee_piasters;
  if v_order_total_piasters<v_policy.threshold_piasters then
    raise exception 'هذا الطلب لا يصل إلى حد الطلبات عالية القيمة' using errcode='22023';
  end if;

  select id,support_case_id into v_existing_id,v_existing_case
  from public.high_value_delivery_partner_support_requests
  where delivery_request_id=p_delivery_request_id
    and status in ('submitted','in_review')
  for update;
  if v_existing_id is not null then
    return v_existing_id;
  end if;

  v_message:='طلب مساندة لطلب توصيل عالي القيمة.'||E'\n'
    ||'رقم طلب التوصيل: '||p_delivery_request_id::text||E'\n'
    ||'إجمالي الطلب المحسوب من الخادم: '||v_order_total_piasters::text||' قرش.'||E'\n'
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
    p_delivery_request_id,v_food.id,v_dispatch.restaurant_organization_id,
    v_dispatch.delivery_organization_id,v_user,v_case_id,
    v_order_total_piasters,v_policy.threshold_piasters,v_policy.policy_version,trim(p_reason)
  ) returning id into v_request_id;

  return v_request_id;
end;
$function$;

revoke all on function public.request_high_value_delivery_partner_support(uuid,text) from public,anon;
grant execute on function public.request_high_value_delivery_partner_support(uuid,text) to authenticated;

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
