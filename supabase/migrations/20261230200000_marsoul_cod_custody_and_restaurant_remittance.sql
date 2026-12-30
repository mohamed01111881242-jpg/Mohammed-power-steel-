-- Full COD custody and restaurant remittance lifecycle for the isolated Marsoul lane.
-- Additive only; this migration is validated on disposable CI databases and is not applied to production.

alter table public.marsoul_jobs
  add column if not exists food_order_request_id uuid references public.service_requests(id) on delete restrict,
  add column if not exists restaurant_organization_id uuid references public.organizations(id) on delete restrict,
  add column if not exists cod_order_total_egp numeric(12,2) not null default 0 check (cod_order_total_egp >= 0),
  add column if not exists cod_snapshot_at timestamptz,
  add column if not exists restaurant_paid_at timestamptz,
  add column if not exists restaurant_paid_by uuid references auth.users(id),
  add column if not exists restaurant_cod_confirmed_at timestamptz,
  add column if not exists restaurant_cod_confirmed_by uuid references auth.users(id);

create index if not exists marsoul_jobs_pending_restaurant_cod
  on public.marsoul_jobs(restaurant_organization_id, restaurant_cod_confirmed_at, created_at desc)
  where cod_order_total_egp > 0 and status = 'delivered';

-- Add the explicit restaurant-payment debit type while preserving the existing ledger vocabulary.
alter table public.marsoul_courier_wallet_ledger
  drop constraint if exists marsoul_courier_wallet_ledger_entry_type_check;
alter table public.marsoul_courier_wallet_ledger
  add constraint marsoul_courier_wallet_ledger_entry_type_check
  check (entry_type in (
    'delivery_earning','platform_share','incentive','custody_received','custody_returned',
    'collection_due','collection_remitted','adjustment','payout','restaurant_payment'
  ));

-- Freeze the food order total and restaurant identity from immutable line-item snapshots.
-- Non-food delivery requests retain a zero COD amount.
create or replace function public.marsoul_capture_cod_snapshot()
returns trigger
language plpgsql
security definer
set search_path=''
as $$
declare
  v_food_request_id uuid;
  v_restaurant_count integer;
  v_restaurant_id uuid;
  v_total numeric(12,2);
begin
  select case when parent.request_type='food_order' then parent.id else null end
    into v_food_request_id
  from public.service_requests delivery
  left join public.service_requests parent on parent.id=delivery.parent_request_id
  where delivery.id=new.source_request_id;

  if v_food_request_id is null then
    new.food_order_request_id:=null;
    new.restaurant_organization_id:=null;
    new.cod_order_total_egp:=0;
    new.cod_snapshot_at:=null;
    return new;
  end if;

  select count(distinct restaurant_organization_id),
         (array_agg(distinct restaurant_organization_id))[1],
         coalesce(sum(line_total_egp),0)::numeric(12,2)
    into v_restaurant_count,v_restaurant_id,v_total
  from public.restaurant_order_items
  where request_id=v_food_request_id;

  if v_restaurant_count<>1 or v_total<=0 then
    raise exception 'طلب الطعام غير مكتمل أو مرتبط بأكثر من مطعم؛ لا يمكن إنشاء تحصيل COD';
  end if;

  new.food_order_request_id:=v_food_request_id;
  new.restaurant_organization_id:=v_restaurant_id;
  new.cod_order_total_egp:=v_total;
  new.cod_snapshot_at:=now();
  return new;
end;
$$;

drop trigger if exists marsoul_capture_cod_snapshot on public.marsoul_jobs;
create trigger marsoul_capture_cod_snapshot
before insert or update of source_request_id on public.marsoul_jobs
for each row execute function public.marsoul_capture_cod_snapshot();

revoke all on function public.marsoul_capture_cod_snapshot() from public,anon,authenticated;

-- Lock the courier wallet row, debit custody once, and only then reveal restaurant/customer/order details.
create or replace function public.marsoul_courier_pay_restaurant(p_assignment_id uuid)
returns jsonb
language plpgsql
security definer
set search_path=''
as $$
declare
  v_user uuid := (select auth.uid());
  v_assignment public.marsoul_delivery_assignments%rowtype;
  v_job public.marsoul_jobs%rowtype;
  v_custody numeric(12,2);
  v_items jsonb;
  v_restaurant_name text;
  v_customer_name text;
  v_customer_phone text;
  v_already_paid boolean := false;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;

  select * into v_assignment
  from public.marsoul_delivery_assignments
  where id=p_assignment_id and courier_user_id=v_user
  for update;
  if v_assignment.id is null or v_assignment.status<>'heading_to_pickup' then
    raise exception 'يجب أن تكون المهمة في مرحلة التوجه للمطعم';
  end if;

  select * into v_job from public.marsoul_jobs where id=v_assignment.job_id for update;
  if v_job.status<>'assigned' then raise exception 'حالة المهمة لا تسمح بدفع المطعم'; end if;
  if v_job.cod_order_total_egp<=0 or v_job.food_order_request_id is null then
    return jsonb_build_object('status','not_required','message','لا توجد قيمة طلب طعام مستحقة الدفع في هذه المهمة');
  end if;
  if v_job.restaurant_paid_at is not null then
    if v_job.restaurant_paid_by is distinct from v_user then
      raise exception 'تم تسجيل دفع المطعم بواسطة مندوب آخر';
    end if;
    v_already_paid:=true;
  else
    perform 1 from public.marsoul_courier_profiles where user_id=v_user for update;
    select coalesce(sum(amount_egp),0)::numeric(12,2)
      into v_custody
    from public.marsoul_courier_wallet_ledger
    where courier_user_id=v_user and account_type='custody';

    if v_custody<v_job.cod_order_total_egp then
      raise exception 'رصيد العهدة غير كافٍ لدفع المطعم. المطلوب % جنيه والمتاح % جنيه',
        v_job.cod_order_total_egp,v_custody;
    end if;

    insert into public.marsoul_courier_wallet_ledger
      (courier_user_id,job_id,account_type,entry_type,amount_egp,idempotency_key,description)
    values
      (v_user,v_job.id,'custody','restaurant_payment',-v_job.cod_order_total_egp,
       'marsoul:job:'||v_job.id::text||':restaurant-payment',
       'Courier paid restaurant from available custody')
    on conflict(idempotency_key) do nothing;

    update public.marsoul_jobs
      set restaurant_paid_at=now(),restaurant_paid_by=v_user,updated_at=now()
    where id=v_job.id and restaurant_paid_at is null;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
      'item_name',item_name,'variant_name',variant_name,'quantity',quantity,
      'unit_price_egp',unit_price_egp,'extras_total_egp',extras_total_egp,
      'line_total_egp',line_total_egp,'addons',addons
    ) order by created_at,id),'[]'::jsonb)
    into v_items
  from public.restaurant_order_items
  where request_id=v_job.food_order_request_id;

  select name into v_restaurant_name
  from public.organizations where id=v_job.restaurant_organization_id;
  select full_name,phone into v_customer_name,v_customer_phone
  from public.profiles where id=v_job.customer_user_id;

  if not v_already_paid then
    insert into public.marsoul_delivery_events(job_id,assignment_id,actor_user_id,event_type,details)
    values(v_job.id,v_assignment.id,v_user,'restaurant_paid_from_custody',
      jsonb_build_object('amount_egp',v_job.cod_order_total_egp,'restaurant_organization_id',v_job.restaurant_organization_id));
  end if;

  return jsonb_build_object(
    'status',case when v_already_paid then 'already_paid' else 'restaurant_paid' end,
    'restaurant_name',coalesce(v_restaurant_name,'المطعم'),
    'restaurant_organization_id',v_job.restaurant_organization_id,
    'food_order_request_id',v_job.food_order_request_id,
    'cod_order_total_egp',v_job.cod_order_total_egp,
    'customer_name',coalesce(v_customer_name,'العميل'),
    'customer_phone',v_customer_phone,
    'dropoff_address',v_job.dropoff_address,
    'items',v_items
  );
end;
$$;

-- Pickup cannot be confirmed until any restaurant COD prepayment has been completed.
create or replace function public.marsoul_update_job_status(p_assignment_id uuid,p_next_status text)
returns jsonb
language plpgsql
security definer
set search_path=''
as $$
declare
  v_user uuid := (select auth.uid());
  v_assignment public.marsoul_delivery_assignments%rowtype;
  v_job public.marsoul_jobs%rowtype;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_next_status='delivered' then
    raise exception 'تأكيد التسليم يتطلب رمز العميل من خلال إجراء إثبات التسليم';
  end if;
  select * into v_assignment
  from public.marsoul_delivery_assignments
  where id=p_assignment_id and courier_user_id=v_user
  for update;
  if v_assignment.id is null then raise exception 'Assignment not found' using errcode='42501'; end if;

  if not (
    (v_assignment.status='accepted' and p_next_status='heading_to_pickup') or
    (v_assignment.status='heading_to_pickup' and p_next_status='picked_up') or
    (v_assignment.status='picked_up' and p_next_status='heading_to_customer')
  ) then
    raise exception 'Invalid status transition';
  end if;

  if p_next_status='picked_up' then
    select * into v_job from public.marsoul_jobs where id=v_assignment.job_id for update;
    if v_job.cod_order_total_egp>0 and v_job.restaurant_paid_at is null then
      raise exception 'يجب دفع المطعم من العهدة قبل تأكيد استلام طلب الطعام';
    end if;
  end if;

  update public.marsoul_delivery_assignments
    set status=p_next_status,updated_at=now(),
        picked_up_at=case when p_next_status='picked_up' then now() else picked_up_at end
  where id=v_assignment.id;
  update public.marsoul_jobs
    set status=case when p_next_status='picked_up' then 'picked_up' else status end,
        updated_at=now()
  where id=v_assignment.job_id;
  insert into public.marsoul_delivery_events(job_id,assignment_id,actor_user_id,event_type)
  values(v_assignment.job_id,v_assignment.id,v_user,p_next_status);
  return jsonb_build_object('status',p_next_status);
end;
$$;

-- Delivery proof now includes the complete COD amount. The full amount is recorded as cash
-- in custody and as a matching amount owed to the restaurant. Delivery-fee cash remains separate.
drop function if exists public.marsoul_courier_submit_delivery_proof(uuid,text,numeric);

create function public.marsoul_courier_submit_delivery_proof(
  p_assignment_id uuid,
  p_customer_code text,
  p_collected_delivery_fee_egp numeric default 0,
  p_collected_cod_egp numeric default 0
) returns jsonb
language plpgsql
security definer
set search_path=''
as $$
declare
  v_user uuid := (select auth.uid());
  v_assignment public.marsoul_delivery_assignments%rowtype;
  v_job public.marsoul_jobs%rowtype;
  v_incentive numeric(12,2);
  v_net numeric(12,2);
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if length(coalesce(p_customer_code,''))<>6 or p_customer_code !~ '^[0-9]{6}$' then
    raise exception 'أدخل رمز التسليم المكوّن من 6 أرقام';
  end if;

  select * into v_assignment
  from public.marsoul_delivery_assignments
  where id=p_assignment_id and courier_user_id=v_user
  for update;
  if v_assignment.id is null or v_assignment.status<>'heading_to_customer' then
    raise exception 'المهمة ليست في مرحلة التسليم للعميل';
  end if;

  select * into v_job from public.marsoul_jobs where id=v_assignment.job_id for update;
  if v_job.status<>'picked_up' or v_job.customer_delivery_confirmed_at is not null then
    raise exception 'حالة المهمة لا تسمح بإثبات التسليم';
  end if;
  if v_job.delivery_proof_code_hash is null or v_job.delivery_proof_issued_at<now()-interval '10 minutes' then
    raise exception 'رمز العميل غير موجود أو انتهت صلاحيته؛ اطلب من العميل إصدار رمز جديد';
  end if;
  if v_job.delivery_proof_attempts>=5 then
    raise exception 'تم إيقاف المحاولات؛ اطلب من العميل إصدار رمز جديد';
  end if;
  if md5(v_job.id::text||':'||p_customer_code||':'||v_job.customer_user_id::text)<>v_job.delivery_proof_code_hash then
    update public.marsoul_jobs
      set delivery_proof_attempts=delivery_proof_attempts+1,updated_at=now()
    where id=v_job.id;
    return jsonb_build_object('status','invalid_code','attempts_remaining',greatest(0,4-v_job.delivery_proof_attempts));
  end if;

  if p_collected_delivery_fee_egp is null or p_collected_delivery_fee_egp<0
     or p_collected_delivery_fee_egp>v_job.delivery_fee_egp then
    raise exception 'قيمة تحصيل التوصيل يجب أن تكون بين صفر وأجرة التوصيل المعتمدة';
  end if;
  if p_collected_cod_egp is null or p_collected_cod_egp<0 then
    raise exception 'قيمة تحصيل طلب الطعام غير صحيحة';
  end if;
  if v_job.cod_order_total_egp>0 then
    if v_job.restaurant_paid_at is null then
      raise exception 'يجب تسجيل دفع المطعم من العهدة قبل إتمام طلب الطعام';
    end if;
    if p_collected_cod_egp<>v_job.cod_order_total_egp then
      raise exception 'يجب تحصيل قيمة طلب الطعام كاملة: % جنيه',v_job.cod_order_total_egp;
    end if;
  elsif p_collected_cod_egp<>0 then
    raise exception 'لا توجد قيمة COD معتمدة لهذه المهمة';
  end if;

  select numeric_value into v_incentive
  from public.marsoul_settings
  where setting_key='courier_incentive_per_delivered_order_egp';

  v_net:=round(v_job.delivery_fee_egp*0.85,2);

  update public.marsoul_jobs
    set status='delivered',customer_delivery_confirmed_at=now(),
        courier_collected_delivery_fee_egp=p_collected_delivery_fee_egp,updated_at=now()
  where id=v_job.id;
  update public.marsoul_delivery_assignments
    set status='delivered',delivered_at=now(),updated_at=now()
  where id=v_assignment.id;

  insert into public.marsoul_courier_wallet_ledger
    (courier_user_id,job_id,account_type,entry_type,amount_egp,idempotency_key,description)
  values
    (v_user,v_job.id,'earnings','delivery_earning',v_net,'marsoul:job:'||v_job.id::text||':courier-earning','85% courier share'),
    (v_user,v_job.id,'earnings','incentive',coalesce(v_incentive,4),'marsoul:job:'||v_job.id::text||':incentive','Admin-controlled completion incentive')
  on conflict(idempotency_key) do nothing;

  if p_collected_delivery_fee_egp>0 then
    insert into public.marsoul_courier_wallet_ledger
      (courier_user_id,job_id,account_type,entry_type,amount_egp,idempotency_key,description)
    values(v_user,v_job.id,'custody','custody_received',p_collected_delivery_fee_egp,
      'marsoul:job:'||v_job.id::text||':delivery-fee-cash','Delivery fee cash recorded at customer handoff')
    on conflict(idempotency_key) do nothing;
  end if;

  if p_collected_cod_egp>0 then
    insert into public.marsoul_courier_wallet_ledger
      (courier_user_id,job_id,account_type,entry_type,amount_egp,idempotency_key,description)
    values
      (v_user,v_job.id,'custody','custody_received',p_collected_cod_egp,
       'marsoul:job:'||v_job.id::text||':cod-cash','Cash collected from customer for restaurant order'),
      (v_user,v_job.id,'collection_due','collection_due',p_collected_cod_egp,
       'marsoul:job:'||v_job.id::text||':restaurant-remittance-due','COD collected and owed to restaurant')
    on conflict(idempotency_key) do nothing;
  end if;

  insert into public.marsoul_platform_wallet_ledger(job_id,entry_type,amount_egp,idempotency_key,description)
  values(v_job.id,'delivery_share',round(v_job.delivery_fee_egp*0.15,2),
    'marsoul:job:'||v_job.id::text||':platform-share','15% Maaref share')
  on conflict(idempotency_key) do nothing;

  insert into public.marsoul_delivery_events(job_id,assignment_id,actor_user_id,event_type,details)
  values(v_job.id,v_assignment.id,v_user,'customer_delivery_confirmed',
    jsonb_build_object('collected_delivery_fee_egp',p_collected_delivery_fee_egp,
                       'collected_cod_egp',p_collected_cod_egp));

  return jsonb_build_object(
    'status','delivered','customer_confirmed',true,
    'collected_delivery_fee_egp',p_collected_delivery_fee_egp,
    'collected_cod_egp',p_collected_cod_egp,
    'restaurant_remittance_due_egp',p_collected_cod_egp,
    'courier_earning_egp',v_net,
    'platform_share_egp',round(v_job.delivery_fee_egp*0.15,2)
  );
end;
$$;

-- The restaurant can confirm only its own delivered COD order. The confirmation consumes
-- the collected cash and closes the matching remittance debt in one transaction.
create or replace function public.marsoul_restaurant_list_pending_cod_remittances()
returns table(
  job_id uuid,food_order_request_id uuid,courier_user_id uuid,courier_name text,
  cod_order_total_egp numeric,delivered_at timestamptz,customer_name text,
  restaurant_organization_id uuid,restaurant_name text
)
language plpgsql
stable
security definer
set search_path=''
as $$
begin
  if (select auth.uid()) is null then raise exception 'Authentication required' using errcode='42501'; end if;
  return query
  select j.id,j.food_order_request_id,a.courier_user_id,p.display_name,
         j.cod_order_total_egp,j.customer_delivery_confirmed_at,cp.full_name,
         j.restaurant_organization_id,o.name
  from public.marsoul_jobs j
  join public.memberships m
    on m.organization_id=j.restaurant_organization_id
   and m.user_id=(select auth.uid())
   and m.member_role in ('owner','admin','manager')
  left join lateral (
    select da.courier_user_id
    from public.marsoul_delivery_assignments da
    where da.job_id=j.id and da.status='delivered'
    order by da.delivered_at desc limit 1
  ) a on true
  left join public.marsoul_courier_profiles p on p.user_id=a.courier_user_id
  left join public.profiles cp on cp.id=j.customer_user_id
  left join public.organizations o on o.id=j.restaurant_organization_id
  where j.status='delivered'
    and j.cod_order_total_egp>0
    and j.restaurant_cod_confirmed_at is null
  order by j.customer_delivery_confirmed_at desc
  limit 100;
end;
$$;

create or replace function public.marsoul_restaurant_confirm_cod_remittance(p_job_id uuid)
returns jsonb
language plpgsql
security definer
set search_path=''
as $$
declare
  v_user uuid := (select auth.uid());
  v_job public.marsoul_jobs%rowtype;
  v_courier uuid;
  v_custody numeric(12,2);
  v_due numeric(12,2);
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  select * into v_job from public.marsoul_jobs where id=p_job_id for update;
  if v_job.id is null or v_job.status<>'delivered' or v_job.cod_order_total_egp<=0 then
    raise exception 'لا يوجد تحصيل COD مكتمل لهذا الطلب';
  end if;
  if not exists (
    select 1 from public.memberships m
    where m.organization_id=v_job.restaurant_organization_id
      and m.user_id=v_user and m.member_role in ('owner','admin','manager')
  ) then
    raise exception 'غير مصرح للمطعم بتأكيد هذا التحصيل' using errcode='42501';
  end if;
  if v_job.restaurant_cod_confirmed_at is not null then
    return jsonb_build_object('status','already_confirmed','job_id',v_job.id);
  end if;

  select courier_user_id into v_courier
  from public.marsoul_delivery_assignments
  where job_id=v_job.id and status='delivered'
  order by delivered_at desc limit 1;
  if v_courier is null then raise exception 'تعذر تحديد المندوب المنفذ'; end if;

  perform 1 from public.marsoul_courier_profiles where user_id=v_courier for update;
  select coalesce(sum(amount_egp) filter(where account_type='custody'),0),
         coalesce(sum(amount_egp) filter(where account_type='collection_due'),0)
    into v_custody,v_due
  from public.marsoul_courier_wallet_ledger
  where courier_user_id=v_courier;

  if v_custody<v_job.cod_order_total_egp or v_due<v_job.cod_order_total_egp then
    raise exception 'رصيد العهدة أو مديونية التحصيل لا يغطي قيمة التحويل للمطعم';
  end if;

  insert into public.marsoul_courier_wallet_ledger
    (courier_user_id,job_id,account_type,entry_type,amount_egp,idempotency_key,description)
  values
    (v_courier,v_job.id,'custody','custody_returned',-v_job.cod_order_total_egp,
     'marsoul:job:'||v_job.id::text||':cod-custody-remitted','Cash handed to restaurant and confirmed'),
    (v_courier,v_job.id,'collection_due','collection_remitted',-v_job.cod_order_total_egp,
     'marsoul:job:'||v_job.id::text||':cod-remittance-closed','Restaurant confirmed COD receipt')
  on conflict(idempotency_key) do nothing;

  update public.marsoul_jobs
    set restaurant_cod_confirmed_at=now(),restaurant_cod_confirmed_by=v_user,updated_at=now()
  where id=v_job.id and restaurant_cod_confirmed_at is null;

  insert into public.marsoul_delivery_events(job_id,actor_user_id,event_type,details)
  values(v_job.id,v_user,'restaurant_confirmed_cod_remittance',
    jsonb_build_object('amount_egp',v_job.cod_order_total_egp,'courier_user_id',v_courier));

  return jsonb_build_object('status','confirmed','job_id',v_job.id,
    'amount_egp',v_job.cod_order_total_egp,'courier_user_id',v_courier);
end;
$$;

revoke all on function public.marsoul_courier_pay_restaurant(uuid) from public,anon;
revoke all on function public.marsoul_courier_submit_delivery_proof(uuid,text,numeric,numeric) from public,anon;
revoke all on function public.marsoul_restaurant_list_pending_cod_remittances() from public,anon;
revoke all on function public.marsoul_restaurant_confirm_cod_remittance(uuid) from public,anon;

grant execute on function public.marsoul_courier_pay_restaurant(uuid) to authenticated;
grant execute on function public.marsoul_courier_submit_delivery_proof(uuid,text,numeric,numeric) to authenticated;
grant execute on function public.marsoul_restaurant_list_pending_cod_remittances() to authenticated;
grant execute on function public.marsoul_restaurant_confirm_cod_remittance(uuid) to authenticated;
