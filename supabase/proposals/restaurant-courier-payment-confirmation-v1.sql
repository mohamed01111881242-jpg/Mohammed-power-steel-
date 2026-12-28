-- PROPOSAL ONLY — DO NOT APPLY TO PRODUCTION. Apply only in disposable PostgreSQL CI.
-- Restaurant-confirmed courier payment flow, reviewed against the read-only
-- Maaref schema on 2026-12-28. Requires disposable PostgreSQL integration tests.
-- This proposal deliberately does not change delivery completion settlement yet.


create table if not exists public.courier_obligation_ledger (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  courier_user_id uuid not null references auth.users(id) on delete restrict,
  obligation_type text not null check (obligation_type in ('custody_debt','remittance_debt')),
  creditor_type text not null check (creditor_type in ('platform','delivery_company')),
  creditor_organization_id uuid references public.organizations(id) on delete restrict,
  source_request_id uuid references public.service_requests(id) on delete restrict,
  source_payment_id uuid,
  movement_type text not null check (movement_type in (
    'opening_balance','restaurant_payment_offset','restaurant_payment_reversal',
    'customer_collection','remittance','adjustment','reversal'
  )),
  amount_egp numeric(12,2) not null check (amount_egp <> 0),
  idempotency_key text not null,
  calculation_snapshot jsonb not null default '{}'::jsonb,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  constraint courier_obligation_creditor_shape check (
    (creditor_type='platform' and creditor_organization_id is null)
    or (creditor_type='delivery_company' and creditor_organization_id is not null)
  ),
  constraint courier_obligation_ledger_idempotency unique (organization_id,idempotency_key)
);

create or replace function private.reject_courier_obligation_ledger_mutation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  raise exception 'Courier obligation ledger is append-only; add a reversal or adjustment instead';
end;
$function$;

drop trigger if exists courier_obligation_ledger_append_only on public.courier_obligation_ledger;
create trigger courier_obligation_ledger_append_only
before update or delete on public.courier_obligation_ledger
for each row execute function private.reject_courier_obligation_ledger_mutation();

create index if not exists courier_obligation_balance_lookup
  on public.courier_obligation_ledger
  (organization_id,courier_user_id,obligation_type,created_at);

create table if not exists public.restaurant_courier_payments (
  id uuid primary key default gen_random_uuid(),
  delivery_request_id uuid not null references public.service_requests(id) on delete restrict,
  food_order_request_id uuid not null references public.service_requests(id) on delete restrict,
  restaurant_organization_id uuid not null references public.organizations(id) on delete restrict,
  courier_organization_id uuid not null references public.organizations(id) on delete restrict,
  courier_user_id uuid not null references auth.users(id) on delete restrict,
  amount_egp numeric(12,2) not null check (amount_egp > 0),
  payment_method text not null check (payment_method in ('cash','bank_transfer','other')),
  status text not null default 'pending_restaurant_confirmation'
    check (status in ('pending_restaurant_confirmation','confirmed','rejected')),
  idempotency_key text not null,
  attempt_no integer not null check (attempt_no > 0),
  requested_by uuid not null references auth.users(id) on delete restrict,
  requested_at timestamptz not null default now(),
  confirmed_by uuid references auth.users(id) on delete restrict,
  confirmed_at timestamptz,
  rejected_by uuid references auth.users(id) on delete restrict,
  rejected_at timestamptz,
  rejection_reason text,
  created_at timestamptz not null default now(),
  constraint restaurant_courier_payments_idempotency
    unique (courier_organization_id,courier_user_id,idempotency_key),
  constraint restaurant_courier_payments_state_shape check (
    (status='pending_restaurant_confirmation' and confirmed_at is null and rejected_at is null)
    or (status='confirmed' and confirmed_at is not null and confirmed_by is not null and rejected_at is null)
    or (status='rejected' and rejected_at is not null and rejected_by is not null and confirmed_at is null)
  )
);

create unique index if not exists restaurant_courier_one_live_payment_per_delivery
  on public.restaurant_courier_payments(delivery_request_id)
  where status in ('pending_restaurant_confirmation','confirmed');

create table if not exists public.restaurant_courier_payment_events (
  id uuid primary key default gen_random_uuid(),
  payment_id uuid not null references public.restaurant_courier_payments(id) on delete restrict,
  event_type text not null check (event_type in ('requested','confirmed','rejected')),
  actor_user_id uuid references auth.users(id) on delete set null,
  event_data jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index if not exists restaurant_courier_payment_events_payment
  on public.restaurant_courier_payment_events(payment_id,created_at);

-- Positive obligation-ledger amounts mean "courier owes creditor".
-- Negative amounts reduce that obligation. A balance must be seeded through
-- reviewed opening_balance entries before restaurant payment confirmation.
-- This proposal intentionally does not guess/import an opening debt from the
-- mixed courier_wallet_ledger.

-- One verified opening balance per courier, obligation and creditor.
-- Corrections must be appended as adjustments, never by rewriting the opening row.
create unique index if not exists courier_obligation_one_opening_balance
  on public.courier_obligation_ledger(
    organization_id,courier_user_id,obligation_type,creditor_type,
    coalesce(creditor_organization_id,'00000000-0000-0000-0000-000000000000'::uuid)
  )
  where movement_type='opening_balance';

create or replace function public.record_courier_obligation_opening_balance(
  p_organization_id uuid,
  p_courier_user_id uuid,
  p_obligation_type text,
  p_creditor_type text,
  p_creditor_organization_id uuid,
  p_amount_egp numeric,
  p_source_reference text,
  p_idempotency_key text
) returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_existing public.courier_obligation_ledger%rowtype;
  v_id uuid;
begin
  if v_user is null then
    raise exception 'Sign in is required' using errcode='42501';
  end if;
  if p_obligation_type is null or p_creditor_type is null
     or p_obligation_type not in ('custody_debt','remittance_debt')
     or p_creditor_type not in ('platform','delivery_company')
     or p_amount_egp is null or p_amount_egp<=0
     or coalesce(length(trim(p_source_reference)),0)<3
     or coalesce(length(trim(p_idempotency_key)),0)<12 then
    raise exception 'Invalid opening balance details';
  end if;
  if not exists(
    select 1 from public.organizations o
    where o.id=p_organization_id and o.account_type='delivery_company'
  ) or not exists(
    select 1 from public.memberships m
    where m.organization_id=p_organization_id and m.user_id=p_courier_user_id
  ) then
    raise exception 'A valid courier membership in a delivery company is required';
  end if;

  if p_creditor_type='platform' then
    if p_creditor_organization_id is not null or not private.is_platform_admin() then
      raise exception 'Platform finance administrator access required' using errcode='42501';
    end if;
  else
    if p_creditor_organization_id is distinct from p_organization_id
       or not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
      raise exception 'Company manager access required for this creditor organization'
        using errcode='42501';
    end if;
  end if;

  select * into v_existing
  from public.courier_obligation_ledger
  where organization_id=p_organization_id
    and idempotency_key=trim(p_idempotency_key);
  if v_existing.id is not null then
    if v_existing.courier_user_id<>p_courier_user_id
       or v_existing.obligation_type<>p_obligation_type
       or v_existing.creditor_type<>p_creditor_type
       or v_existing.creditor_organization_id is distinct from p_creditor_organization_id
       or v_existing.movement_type<>'opening_balance'
       or v_existing.amount_egp<>p_amount_egp
       or v_existing.calculation_snapshot->>'source_reference'<>trim(p_source_reference) then
      raise exception 'Opening balance idempotency key was reused with different details';
    end if;
    return v_existing.id;
  end if;

  if exists(
    select 1 from public.courier_obligation_ledger l
    where l.organization_id=p_organization_id
      and l.courier_user_id=p_courier_user_id
      and l.obligation_type=p_obligation_type
      and l.creditor_type=p_creditor_type
      and l.creditor_organization_id is not distinct from p_creditor_organization_id
      and l.movement_type='opening_balance'
  ) then
    raise exception 'Courier opening balance already exists; use an audited adjustment for corrections';
  end if;

  insert into public.courier_obligation_ledger(
    organization_id,courier_user_id,obligation_type,creditor_type,
    creditor_organization_id,movement_type,amount_egp,idempotency_key,
    calculation_snapshot,created_by
  ) values (
    p_organization_id,p_courier_user_id,p_obligation_type,p_creditor_type,
    p_creditor_organization_id,'opening_balance',p_amount_egp,
    trim(p_idempotency_key),
    jsonb_build_object(
      'source_reference',trim(p_source_reference),
      'recorded_by',v_user,
      'recorded_at',now(),
      'entry_purpose','verified_opening_balance'
    ),
    v_user
  ) returning id into v_id;

  return v_id;
end;
$function$;

revoke all on function public.record_courier_obligation_opening_balance(uuid,uuid,text,text,uuid,numeric,text,text) from public,anon;
grant execute on function public.record_courier_obligation_opening_balance(uuid,uuid,text,text,uuid,numeric,text,text) to authenticated;

create or replace function public.can_request_restaurant_courier_payment(
  p_delivery_request_id uuid
) returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select auth.uid() is not null and exists(
    select 1
    from public.service_requests d
    join public.service_requests f
      on f.id=d.parent_request_id and f.request_type='food_order'
    join public.delivery_courier_assignments a
      on a.delivery_request_id=d.id and a.courier_user_id=auth.uid()
    where d.id=p_delivery_request_id
      and d.request_type='delivery'
      and d.status not in ('completed','cancelled')
      and f.status not in ('completed','cancelled')
      and a.status in ('accepted','heading_to_pickup')
  );
$function$;

-- This preview is intentionally called only after the courier taps
-- "دفع حساب المطعم". It returns restaurant/order details, never customer details.
create or replace function public.get_restaurant_courier_payment_preview(
  p_delivery_request_id uuid
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_delivery public.service_requests%rowtype;
  v_food public.service_requests%rowtype;
  v_assignment public.delivery_courier_assignments%rowtype;
  v_amount numeric(12,2);
  v_items jsonb;
  v_payment public.restaurant_courier_payments%rowtype;
begin
  if v_user is null then raise exception 'Sign in is required' using errcode='42501'; end if;

  select * into v_delivery from public.service_requests
  where id=p_delivery_request_id and request_type='delivery';
  if v_delivery.id is null or v_delivery.parent_request_id is null
     or v_delivery.status in ('completed','cancelled') then
    raise exception 'Restaurant delivery is not available for payment preview';
  end if;

  select * into v_food from public.service_requests
  where id=v_delivery.parent_request_id and request_type='food_order';
  if v_food.id is null or v_food.status in ('completed','cancelled')
     or v_food.targeted_provider_organization_id is null then
    raise exception 'Restaurant food order is not payable';
  end if;

  select * into v_assignment from public.delivery_courier_assignments
  where delivery_request_id=p_delivery_request_id
    and courier_user_id=v_user
    and status in ('accepted','heading_to_pickup')
  for update;
  if v_assignment.id is null then
    raise exception 'Only the assigned courier before pickup can view restaurant payment details'
      using errcode='42501';
  end if;

  select * into v_payment from public.restaurant_courier_payments
  where delivery_request_id=p_delivery_request_id
    and courier_user_id=v_user
    and status in ('pending_restaurant_confirmation','confirmed')
  order by attempt_no desc limit 1;
  if v_payment.id is not null then
    return jsonb_build_object(
      'payment_id',v_payment.id,'status',v_payment.status,
      'amount_egp',v_payment.amount_egp,
      'message',case when v_payment.status='confirmed'
        then 'المطعم أكد استلام المبلغ بالفعل'
        else 'طلب التأكيد مرسل بالفعل وينتظر رد المطعم' end
    );
  end if;

  select coalesce(sum(i.line_total_egp),0),
         coalesce(jsonb_agg(jsonb_build_object(
           'item_name',i.item_name,'variant_name',i.variant_name,
           'quantity',i.quantity,'line_total_egp',i.line_total_egp
         ) order by i.created_at,i.id),'[]'::jsonb)
    into v_amount,v_items
  from public.restaurant_order_items i
  where i.request_id=v_food.id
    and i.restaurant_organization_id=v_food.targeted_provider_organization_id;
  if v_amount<=0 then raise exception 'Authoritative restaurant item total is unavailable'; end if;

  return jsonb_build_object(
    'status','preview','delivery_request_id',p_delivery_request_id,
    'restaurant_organization_id',v_food.targeted_provider_organization_id,
    'restaurant_name',(select o.name from public.organizations o where o.id=v_food.targeted_provider_organization_id),
    'amount_egp',v_amount,'items',v_items,
    'payment_methods',jsonb_build_array('cash','bank_transfer','other'),
    'customer_details_released',false
  );
end;
$function$;

create or replace function public.request_restaurant_courier_payment(
  p_delivery_request_id uuid,
  p_idempotency_key text,
  p_payment_method text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_delivery public.service_requests%rowtype;
  v_food public.service_requests%rowtype;
  v_assignment public.delivery_courier_assignments%rowtype;
  v_restaurant uuid;
  v_amount numeric(12,2);
  v_payment public.restaurant_courier_payments%rowtype;
  v_items jsonb;
  v_attempt integer;
begin
  if v_user is null then raise exception 'Sign in is required' using errcode='42501'; end if;
  if coalesce(length(trim(p_idempotency_key)),0)<12 then
    raise exception 'A valid idempotency key is required';
  end if;
  if p_payment_method not in ('cash','bank_transfer','other') then
    raise exception 'Unsupported payment method';
  end if;

  select * into v_delivery
  from public.service_requests
  where id=p_delivery_request_id and request_type='delivery'
  for update;
  if v_delivery.id is null or v_delivery.parent_request_id is null then
    raise exception 'Restaurant delivery request not found';
  end if;

  select * into v_food
  from public.service_requests
  where id=v_delivery.parent_request_id and request_type='food_order'
  for update;
  if v_food.id is null or v_food.status in ('completed','cancelled') then
    raise exception 'Food order is not payable';
  end if;
  v_restaurant := v_food.targeted_provider_organization_id;
  if v_restaurant is null then raise exception 'Food order has no targeted restaurant'; end if;

  select * into v_assignment
  from public.delivery_courier_assignments
  where delivery_request_id=p_delivery_request_id
    and courier_user_id=v_user
    and status in ('accepted','heading_to_pickup')
  for update;
  if v_assignment.id is null then
    raise exception 'Only the assigned courier before pickup can request restaurant payment'
      using errcode='42501';
  end if;

  select coalesce(sum(i.line_total_egp),0),
         coalesce(jsonb_agg(jsonb_build_object(
           'item_name',i.item_name,'variant_name',i.variant_name,
           'quantity',i.quantity,'line_total_egp',i.line_total_egp
         ) order by i.created_at,i.id),'[]'::jsonb)
    into v_amount,v_items
  from public.restaurant_order_items i
  where i.request_id=v_food.id
    and i.restaurant_organization_id=v_restaurant;
  if v_amount<=0 then raise exception 'Authoritative restaurant item total is unavailable'; end if;

  select * into v_payment
  from public.restaurant_courier_payments
  where courier_organization_id=v_assignment.provider_organization_id
    and courier_user_id=v_user
    and idempotency_key=p_idempotency_key;
  if v_payment.id is not null then
    if v_payment.delivery_request_id<>p_delivery_request_id
       or v_payment.courier_user_id<>v_user then
      raise exception 'Idempotency key was already used for a different courier payment';
    end if;
    return jsonb_build_object('payment_id',v_payment.id,'status',v_payment.status,
      'amount_egp',v_payment.amount_egp,'restaurant_organization_id',v_payment.restaurant_organization_id,
      'restaurant_name',(select o.name from public.organizations o where o.id=v_payment.restaurant_organization_id),
      'items',v_items);
  end if;

  select * into v_payment
  from public.restaurant_courier_payments
  where delivery_request_id=p_delivery_request_id
    and status in ('pending_restaurant_confirmation','confirmed')
  order by attempt_no desc limit 1;
  if v_payment.id is not null then
    if v_payment.courier_user_id<>v_user then
      raise exception 'Payment is already assigned to another courier';
    end if;
    return jsonb_build_object('payment_id',v_payment.id,'status',v_payment.status,
      'amount_egp',v_payment.amount_egp,'restaurant_organization_id',v_payment.restaurant_organization_id,
      'restaurant_name',(select o.name from public.organizations o where o.id=v_payment.restaurant_organization_id),
      'items',v_items);
  end if;

  select coalesce(max(attempt_no),0)+1 into v_attempt
  from public.restaurant_courier_payments
  where delivery_request_id=p_delivery_request_id;

  insert into public.restaurant_courier_payments(
    delivery_request_id,food_order_request_id,restaurant_organization_id,
    courier_organization_id,courier_user_id,amount_egp,payment_method,
    idempotency_key,attempt_no,requested_by
  ) values (
    p_delivery_request_id,v_food.id,v_restaurant,v_assignment.provider_organization_id,
    v_user,v_amount,p_payment_method,p_idempotency_key,v_attempt,v_user
  ) returning * into v_payment;

  insert into public.restaurant_courier_payment_events(payment_id,event_type,actor_user_id,event_data)
  values(v_payment.id,'requested',v_user,jsonb_build_object(
    'amount_egp',v_amount,'payment_method',p_payment_method,'items',v_items
  ));

  -- No customer name, phone, address, coordinates, or map URL is returned here.
  return jsonb_build_object(
    'payment_id',v_payment.id,'status',v_payment.status,
    'amount_egp',v_payment.amount_egp,
    'restaurant_organization_id',v_restaurant,
    'restaurant_name',(select o.name from public.organizations o where o.id=v_restaurant),
    'items',v_items
  );
end;
$function$;


create or replace function public.get_my_courier_three_balance_summary(
  p_organization_id uuid
) returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_custody jsonb;
  v_remittance jsonb;
  v_custody_total numeric(12,2);
  v_remittance_total numeric(12,2);
  v_earnings numeric(12,2);
  v_pending numeric(12,2);
  v_reserved numeric(12,2);
begin
  if v_user is null or not private.is_org_member(p_organization_id)
     or not exists(select 1 from public.organizations
       where id=p_organization_id and account_type='delivery_company') then
    raise exception 'Courier company membership required' using errcode='42501';
  end if;

  select coalesce(sum(amount_egp),0) into v_custody_total
  from public.courier_obligation_ledger
  where organization_id=p_organization_id and courier_user_id=v_user
    and obligation_type='custody_debt';

  select coalesce(jsonb_agg(jsonb_build_object(
    'creditor_type',q.creditor_type,
    'creditor_organization_id',q.creditor_organization_id,
    'creditor_name',q.creditor_name,
    'balance_egp',q.balance_egp
  ) order by q.creditor_type,q.creditor_name),'[]'::jsonb)
  into v_custody
  from (
    select l.creditor_type,l.creditor_organization_id,
      case when l.creditor_type='platform' then 'معارف' else coalesce(o.name,'شركة التوصيل') end creditor_name,
      sum(l.amount_egp)::numeric(12,2) balance_egp
    from public.courier_obligation_ledger l
    left join public.organizations o on o.id=l.creditor_organization_id
    where l.organization_id=p_organization_id and l.courier_user_id=v_user
      and l.obligation_type='custody_debt'
    group by l.creditor_type,l.creditor_organization_id,o.name
  ) q;

  select coalesce(sum(amount_egp),0) into v_remittance_total
  from public.courier_obligation_ledger
  where organization_id=p_organization_id and courier_user_id=v_user
    and obligation_type='remittance_debt';

  select coalesce(jsonb_agg(jsonb_build_object(
    'creditor_type',q.creditor_type,
    'creditor_organization_id',q.creditor_organization_id,
    'creditor_name',q.creditor_name,
    'balance_egp',q.balance_egp
  ) order by q.creditor_type,q.creditor_name),'[]'::jsonb)
  into v_remittance
  from (
    select l.creditor_type,l.creditor_organization_id,
      case when l.creditor_type='platform' then 'معارف' else coalesce(o.name,'شركة التوصيل') end creditor_name,
      sum(l.amount_egp)::numeric(12,2) balance_egp
    from public.courier_obligation_ledger l
    left join public.organizations o on o.id=l.creditor_organization_id
    where l.organization_id=p_organization_id and l.courier_user_id=v_user
      and l.obligation_type='remittance_debt'
    group by l.creditor_type,l.creditor_organization_id,o.name
  ) q;

  select coalesce(sum(amount_egp) filter(where status='posted'),0),
         coalesce(sum(amount_egp) filter(where status='pending_review'),0)
    into v_earnings,v_pending
  from public.courier_wallet_ledger
  where organization_id=p_organization_id and courier_user_id=v_user;

  select coalesce(sum(amount_egp),0) into v_reserved
  from public.courier_payout_requests
  where organization_id=p_organization_id and courier_user_id=v_user
    and status in ('pending','approved');

  return jsonb_build_object(
    'custody_debt_egp',v_custody_total,
    'custody_by_creditor',v_custody,
    'remittance_debt_egp',v_remittance_total,
    'remittance_by_creditor',v_remittance,
    'earnings_balance_egp',v_earnings,
    'pending_earnings_egp',v_pending,
    'payout_reserved_egp',v_reserved,
    'available_for_payout_egp',greatest(0,v_earnings-v_reserved),
    'currency','EGP'
  );
end;
$function$;

revoke all on function public.get_my_courier_three_balance_summary(uuid) from public,anon;
grant execute on function public.get_my_courier_three_balance_summary(uuid) to authenticated;

create or replace function public.get_restaurant_pending_courier_payments(
  p_restaurant_organization_id uuid
) returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_result jsonb;
begin
  if auth.uid() is null or not private.has_org_role(
    p_restaurant_organization_id,array['owner','admin','manager','cashier']
  ) then
    raise exception 'Authorized restaurant manager access required' using errcode='42501';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'payment_id',pay.id,
    'delivery_request_id',pay.delivery_request_id,
    'food_order_request_id',pay.food_order_request_id,
    'amount_egp',pay.amount_egp,
    'payment_method',pay.payment_method,
    'attempt_no',pay.attempt_no,
    'requested_at',pay.requested_at,
    'courier_user_id',pay.courier_user_id,
    'courier_name',coalesce(prof.full_name,'مندوب'),
    'items',(
      select coalesce(jsonb_agg(jsonb_build_object(
        'item_name',i.item_name,'variant_name',i.variant_name,
        'quantity',i.quantity,'line_total_egp',i.line_total_egp
      ) order by i.created_at,i.id),'[]'::jsonb)
      from public.restaurant_order_items i
      where i.request_id=pay.food_order_request_id
        and i.restaurant_organization_id=pay.restaurant_organization_id
    )
  ) order by pay.requested_at),'[]'::jsonb)
  into v_result
  from public.restaurant_courier_payments pay
  left join public.profiles prof on prof.id=pay.courier_user_id
  where pay.restaurant_organization_id=p_restaurant_organization_id
    and pay.status='pending_restaurant_confirmation';

  return v_result;
end;
$function$;

create or replace function public.review_restaurant_courier_payment(
  p_payment_id uuid,
  p_decision text,
  p_rejection_reason text default null
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_payment public.restaurant_courier_payments%rowtype;
  v_delivery public.service_requests%rowtype;
  v_food public.service_requests%rowtype;
  v_assignment public.delivery_courier_assignments%rowtype;
  v_authoritative_amount numeric(12,2);
  v_debt record;
  v_remaining numeric(12,2);
  v_piece numeric(12,2);
  v_new_balance numeric(12,2);
begin
  if v_user is null then raise exception 'Sign in is required' using errcode='42501'; end if;
  if p_decision is null or p_decision not in ('confirmed','rejected') then raise exception 'Invalid payment decision'; end if;

  select * into v_payment
  from public.restaurant_courier_payments
  where id=p_payment_id
  for update;
  if v_payment.id is null then raise exception 'Payment confirmation not found'; end if;
  if v_user=v_payment.courier_user_id then
    raise exception 'Courier cannot confirm their own restaurant payment' using errcode='42501';
  end if;
  if not private.has_org_role(v_payment.restaurant_organization_id,array['owner','admin','manager','cashier']) then
    raise exception 'Authorized restaurant manager access required' using errcode='42501';
  end if;
  if v_payment.status='confirmed' then
    select coalesce(sum(amount_egp),0) into v_new_balance
    from public.courier_obligation_ledger
    where organization_id=v_payment.courier_organization_id
      and courier_user_id=v_payment.courier_user_id
      and obligation_type='custody_debt';
    return jsonb_build_object('payment_id',p_payment_id,'status','confirmed',
      'amount_egp',v_payment.amount_egp,'custody_debt_balance_egp',v_new_balance,
      'already_confirmed',true,'customer_details_gate','payment_confirmed');
  elsif v_payment.status='rejected' then
    return jsonb_build_object('payment_id',p_payment_id,'status','rejected','wallet_changed',false);
  end if;

  select * into v_delivery
  from public.service_requests
  where id=v_payment.delivery_request_id and request_type='delivery'
  for update;
  if v_delivery.id is null or v_delivery.parent_request_id is distinct from v_payment.food_order_request_id
     or v_delivery.status in ('completed','cancelled') then
    raise exception 'Delivery is no longer eligible for restaurant payment confirmation';
  end if;

  select * into v_food
  from public.service_requests
  where id=v_payment.food_order_request_id and request_type='food_order'
  for update;
  if v_food.id is null or v_food.status in ('completed','cancelled')
     or v_food.targeted_provider_organization_id is distinct from v_payment.restaurant_organization_id then
    raise exception 'Food order or restaurant no longer matches this payment';
  end if;

  select * into v_assignment
  from public.delivery_courier_assignments
  where delivery_request_id=v_payment.delivery_request_id
    and courier_user_id=v_payment.courier_user_id
    and provider_organization_id=v_payment.courier_organization_id
    and status in ('accepted','heading_to_pickup')
  for update;
  if v_assignment.id is null then
    raise exception 'Courier assignment is no longer eligible for payment confirmation';
  end if;

  select coalesce(sum(i.line_total_egp),0) into v_authoritative_amount
  from public.restaurant_order_items i
  where i.request_id=v_payment.food_order_request_id
    and i.restaurant_organization_id=v_payment.restaurant_organization_id;
  if v_authoritative_amount<=0 or v_authoritative_amount<>v_payment.amount_egp then
    raise exception 'Restaurant payable amount changed; create a new payment request';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(
    v_payment.courier_organization_id::text||':'||v_payment.courier_user_id::text,0
  ));

  if p_decision='rejected' then
    if coalesce(length(trim(p_rejection_reason)),0)<3 then
      raise exception 'A rejection reason is required';
    end if;
    update public.restaurant_courier_payments
      set status='rejected',rejected_by=v_user,rejected_at=now(),
          rejection_reason=left(trim(p_rejection_reason),500)
    where id=p_payment_id;
    insert into public.restaurant_courier_payment_events(payment_id,event_type,actor_user_id,event_data)
    values(p_payment_id,'rejected',v_user,jsonb_build_object('reason',left(trim(p_rejection_reason),500)));
    return jsonb_build_object('payment_id',p_payment_id,'status','rejected','wallet_changed',false);
  end if;

  -- Consume the courier's existing custody debt FIFO by creditor.
  -- No debt balance means fail closed: do not mark payment confirmed.
  v_remaining := v_payment.amount_egp;
  for v_debt in
    select creditor_type,creditor_organization_id,
           sum(amount_egp)::numeric(12,2) as balance,
           min(created_at) as first_at
    from public.courier_obligation_ledger
    where organization_id=v_payment.courier_organization_id
      and courier_user_id=v_payment.courier_user_id
      and obligation_type='custody_debt'
    group by creditor_type,creditor_organization_id
    having sum(amount_egp)>0
    order by min(created_at),creditor_type,creditor_organization_id
  loop
    exit when v_remaining<=0;
    v_piece := least(v_remaining,v_debt.balance);
    insert into public.courier_obligation_ledger(
      organization_id,courier_user_id,obligation_type,creditor_type,
      creditor_organization_id,source_request_id,source_payment_id,
      movement_type,amount_egp,idempotency_key,calculation_snapshot,created_by
    ) values (
      v_payment.courier_organization_id,v_payment.courier_user_id,'custody_debt',
      v_debt.creditor_type,v_debt.creditor_organization_id,
      v_payment.food_order_request_id,p_payment_id,'restaurant_payment_offset',
      -v_piece,'restaurant-payment-offset:'||p_payment_id::text||':'||
        coalesce(v_debt.creditor_organization_id::text,'platform'),
      jsonb_build_object('payment_id',p_payment_id,'confirmed_amount_egp',v_payment.amount_egp,
        'creditor_type',v_debt.creditor_type,'allocated_amount_egp',v_piece),
      v_user
    );
    v_remaining := v_remaining-v_piece;
  end loop;

  if v_remaining>0 then
    raise exception 'Courier custody debt balance is insufficient; payment cannot be posted';
  end if;

  update public.restaurant_courier_payments
    set status='confirmed',confirmed_by=v_user,confirmed_at=now()
  where id=p_payment_id;

  insert into public.restaurant_courier_payment_events(payment_id,event_type,actor_user_id,event_data)
  values(p_payment_id,'confirmed',v_user,jsonb_build_object(
    'amount_egp',v_payment.amount_egp,'courier_user_id',v_payment.courier_user_id
  ));

  select coalesce(sum(amount_egp),0) into v_new_balance
  from public.courier_obligation_ledger
  where organization_id=v_payment.courier_organization_id
    and courier_user_id=v_payment.courier_user_id
    and obligation_type='custody_debt';

  return jsonb_build_object(
    'payment_id',p_payment_id,'status','confirmed',
    'amount_egp',v_payment.amount_egp,'custody_debt_balance_egp',v_new_balance,
    'customer_details_gate','payment_confirmed'
  );
end;
$function$;

-- Handoff authorization patch requirement:
-- Update public.get_delivery_handoff(uuid) in a separately reviewed migration.
-- For food-order child deliveries, require a confirmed row in
-- restaurant_courier_payments for the exact delivery_request_id before returning
-- customer details. Keep existing requester/org authorization unchanged.
-- For non-food deliveries, preserve the current picked_up/heading_to_customer/
-- delivered courier status gate. Do not return details from the payment-request
-- RPC above.



-- Food-order customer details are released to the assigned courier only after
-- the restaurant has confirmed the payment. Non-food delivery behavior and
-- requester / organization-member access remain unchanged.
create or replace function public.get_delivery_handoff(p_delivery_request_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_request public.service_requests%rowtype;
  v_customer_request public.service_requests%rowtype;
  v_customer_request_id uuid;
  v_details public.delivery_handoff_details%rowtype;
  v_allowed boolean := false;
begin
  if auth.uid() is null then
    raise exception 'Sign in is required' using errcode='42501';
  end if;

  select * into v_request
  from public.service_requests r
  where r.id=p_delivery_request_id and r.request_type='delivery';
  if v_request.id is null then raise exception 'Delivery request not found'; end if;

  v_customer_request_id:=coalesce(v_request.parent_request_id,v_request.id);

  select * into v_details
  from public.delivery_handoff_details d
  where d.request_id=v_customer_request_id;
  if v_details.request_id is null then raise exception 'Customer delivery details are not available yet'; end if;

  select * into v_customer_request
  from public.service_requests r
  where r.id=v_details.request_id;
  if v_customer_request.id is null then raise exception 'Customer request not found'; end if;

  if v_customer_request.created_by=auth.uid()
     or (
       v_customer_request.organization_id is not null
       and private.is_org_member(v_customer_request.organization_id)
     ) then
    v_allowed:=true;
  else
    select exists(
      select 1
      from public.delivery_courier_assignments a
      where a.delivery_request_id=p_delivery_request_id
        and a.courier_user_id=auth.uid()
        and (
          (
            v_customer_request.request_type='food_order'
            and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer','delivered')
            and exists(
              select 1
              from public.restaurant_courier_payments pay
              where pay.delivery_request_id=p_delivery_request_id
                and pay.courier_user_id=auth.uid()
                and pay.status='confirmed'
            )
          )
          or (
            v_customer_request.request_type<>'food_order'
            and a.status in ('picked_up','heading_to_customer','delivered')
          )
        )
    ) into v_allowed;
  end if;

  if not v_allowed then
    raise exception 'Customer details are available to the requester or an authorized assigned courier after payment confirmation'
      using errcode='42501';
  end if;

  return jsonb_build_object(
    'contact_name',v_details.contact_name,
    'contact_phone',v_details.contact_phone,
    'dropoff_address',v_details.dropoff_address,
    'dropoff_latitude',v_details.dropoff_latitude,
    'dropoff_longitude',v_details.dropoff_longitude,
    'map_url','https://www.openstreetmap.org/?mlat='||v_details.dropoff_latitude::text||
      '&mlon='||v_details.dropoff_longitude::text||'#map=17/'||
      v_details.dropoff_latitude::text||'/'||v_details.dropoff_longitude::text
  );
end;
$function$;

-- Direct table access is intentionally disabled. All reads/writes go through
-- the authenticated, organization-scoped RPCs above.
revoke all on public.courier_obligation_ledger from public, anon, authenticated;
revoke all on public.restaurant_courier_payments from public, anon, authenticated;
revoke all on public.restaurant_courier_payment_events from public, anon, authenticated;
revoke all on function public.can_request_restaurant_courier_payment(uuid) from public, anon;
revoke all on function public.get_restaurant_courier_payment_preview(uuid) from public, anon;
grant execute on function public.can_request_restaurant_courier_payment(uuid) to authenticated;
grant execute on function public.get_restaurant_courier_payment_preview(uuid) to authenticated;
revoke all on function public.request_restaurant_courier_payment(uuid,text,text) from public, anon;
revoke all on function public.get_restaurant_pending_courier_payments(uuid) from public, anon;
revoke all on function public.review_restaurant_courier_payment(uuid,text,text) from public, anon;
grant execute on function public.request_restaurant_courier_payment(uuid,text,text) to authenticated;
grant execute on function public.get_restaurant_pending_courier_payments(uuid) to authenticated;
grant execute on function public.review_restaurant_courier_payment(uuid,text,text) to authenticated;


