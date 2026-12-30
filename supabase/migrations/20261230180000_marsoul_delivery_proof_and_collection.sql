-- Marsoul delivery proof and cash collection guard.
-- This migration is additive and remains behind PR review; never applied to production here.
alter table public.marsoul_jobs
  add column if not exists delivery_proof_code_hash text,
  add column if not exists delivery_proof_issued_at timestamptz,
  add column if not exists delivery_proof_attempts integer not null default 0,
  add column if not exists customer_delivery_confirmed_at timestamptz,
  add column if not exists courier_collected_delivery_fee_egp numeric(12,2) not null default 0
    check (courier_collected_delivery_fee_egp >= 0);

create index if not exists marsoul_jobs_delivery_proof_expiry
  on public.marsoul_jobs(delivery_proof_issued_at)
  where delivery_proof_code_hash is not null and customer_delivery_confirmed_at is null;

-- A customer can issue/rotate their own one-time delivery code only for their assigned job.
create or replace function public.marsoul_customer_issue_delivery_code(p_job_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare
  v_user uuid := (select auth.uid());
  v_job public.marsoul_jobs%rowtype;
  v_code text;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  select * into v_job from public.marsoul_jobs
   where id=p_job_id and customer_user_id=v_user for update;
  if v_job.id is null then raise exception 'Delivery task not found' using errcode='42501'; end if;
  if v_job.status not in ('assigned','picked_up') then
    raise exception 'رمز الاستلام متاح بعد إسناد المهمة وحتى تأكيد التسليم فقط';
  end if;
  if v_job.customer_delivery_confirmed_at is not null then
    raise exception 'تم تأكيد التسليم بالفعل';
  end if;
  if v_job.delivery_proof_issued_at is not null and v_job.delivery_proof_issued_at > now()-interval '60 seconds' then
    raise exception 'انتظر دقيقة قبل إصدار رمز جديد';
  end if;
  v_code:=lpad(floor(random()*1000000)::integer::text,6,'0');
  update public.marsoul_jobs
    set delivery_proof_code_hash=md5(id::text||':'||v_code||':'||v_user::text),
        delivery_proof_issued_at=now(),delivery_proof_attempts=0,updated_at=now()
  where id=p_job_id;
  insert into public.marsoul_delivery_events(job_id,actor_user_id,event_type)
  values(p_job_id,v_user,'customer_delivery_code_issued');
  return jsonb_build_object('delivery_code',v_code,'expires_in_seconds',600);
end;
$$;

-- The customer can see their own active deliveries and request the one-time handoff code.
create or replace function public.marsoul_customer_list_active_deliveries()
returns table(job_id uuid,status text,pickup_city text,dropoff_city text,
  courier_name text,delivery_fee_egp numeric,delivery_proof_issued_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
begin
  if (select auth.uid()) is null then raise exception 'Authentication required' using errcode='42501'; end if;
  return query
  select j.id,j.status,j.pickup_city,j.dropoff_city,p.display_name,j.delivery_fee_egp,j.delivery_proof_issued_at
  from public.marsoul_jobs j
  left join lateral (
    select a.courier_user_id from public.marsoul_delivery_assignments a
    where a.job_id=j.id and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')
    order by a.accepted_at desc limit 1
  ) a on true
  left join public.marsoul_courier_profiles p on p.user_id=a.courier_user_id
  where j.customer_user_id=(select auth.uid())
    and j.status in ('assigned','picked_up')
  order by j.updated_at desc limit 50;
end;
$$;

-- Disable the old shortcut: the courier cannot mark a job delivered without customer proof.
create or replace function public.marsoul_update_job_status(p_assignment_id uuid,p_next_status text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid := (select auth.uid()); v_a public.marsoul_delivery_assignments%rowtype;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_next_status='delivered' then
    raise exception 'تأكيد التسليم يتطلب رمز العميل من خلال إجراء إثبات التسليم';
  end if;
  select * into v_a from public.marsoul_delivery_assignments
   where id=p_assignment_id and courier_user_id=v_user for update;
  if v_a.id is null then raise exception 'Assignment not found' using errcode='42501'; end if;
  if not (
    (v_a.status='accepted' and p_next_status='heading_to_pickup') or
    (v_a.status='heading_to_pickup' and p_next_status='picked_up') or
    (v_a.status='picked_up' and p_next_status='heading_to_customer')
  ) then raise exception 'Invalid status transition'; end if;
  update public.marsoul_delivery_assignments set status=p_next_status,updated_at=now(),
    picked_up_at=case when p_next_status='picked_up' then now() else picked_up_at end
  where id=v_a.id;
  update public.marsoul_jobs set status=case when p_next_status='picked_up' then 'picked_up' else status end,
    updated_at=now() where id=v_a.job_id;
  insert into public.marsoul_delivery_events(job_id,assignment_id,actor_user_id,event_type)
  values(v_a.job_id,v_a.id,v_user,p_next_status);
  return jsonb_build_object('status',p_next_status);
end;
$$;

-- Atomic completion: validates the customer's one-time code, records actual delivery-fee cash collected,
-- and books courier/platform shares exactly once in the same transaction.
create or replace function public.marsoul_courier_submit_delivery_proof(
  p_assignment_id uuid,p_customer_code text,p_collected_delivery_fee_egp numeric default 0
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare
  v_user uuid := (select auth.uid());
  v_a public.marsoul_delivery_assignments%rowtype;
  v_j public.marsoul_jobs%rowtype;
  v_incentive numeric(12,2);
  v_net numeric(12,2);
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if length(coalesce(p_customer_code,''))<>6 or p_customer_code !~ '^[0-9]{6}$' then
    raise exception 'أدخل رمز التسليم المكوّن من 6 أرقام';
  end if;
  select * into v_a from public.marsoul_delivery_assignments
   where id=p_assignment_id and courier_user_id=v_user for update;
  if v_a.id is null or v_a.status<>'heading_to_customer' then
    raise exception 'المهمة ليست في مرحلة التسليم للعميل';
  end if;
  select * into v_j from public.marsoul_jobs where id=v_a.job_id for update;
  if v_j.status<>'picked_up' or v_j.customer_delivery_confirmed_at is not null then
    raise exception 'حالة المهمة لا تسمح بإثبات التسليم';
  end if;
  if v_j.delivery_proof_code_hash is null or v_j.delivery_proof_issued_at<now()-interval '10 minutes' then
    raise exception 'رمز العميل غير موجود أو انتهت صلاحيته؛ اطلب من العميل إصدار رمز جديد';
  end if;
  if v_j.delivery_proof_attempts>=5 then raise exception 'تم إيقاف المحاولات؛ اطلب من العميل إصدار رمز جديد'; end if;
  if md5(v_j.id::text||':'||p_customer_code||':'||v_j.customer_user_id::text)<>v_j.delivery_proof_code_hash then
    update public.marsoul_jobs set delivery_proof_attempts=delivery_proof_attempts+1,updated_at=now() where id=v_j.id;
    return jsonb_build_object('status','invalid_code','attempts_remaining',greatest(0,4-v_j.delivery_proof_attempts));
  end if;
  if p_collected_delivery_fee_egp is null or p_collected_delivery_fee_egp<0 or p_collected_delivery_fee_egp>v_j.delivery_fee_egp then
    raise exception 'قيمة التحصيل يجب أن تكون بين صفر وأجرة التوصيل المعتمدة';
  end if;
  select numeric_value into v_incentive from public.marsoul_settings
   where setting_key='courier_incentive_per_delivered_order_egp';
  v_net:=round(v_j.delivery_fee_egp*0.85,2);
  update public.marsoul_jobs set status='delivered',customer_delivery_confirmed_at=now(),
    courier_collected_delivery_fee_egp=p_collected_delivery_fee_egp,updated_at=now()
  where id=v_j.id;
  update public.marsoul_delivery_assignments set status='delivered',delivered_at=now(),updated_at=now()
  where id=v_a.id;
  insert into public.marsoul_courier_wallet_ledger
    (courier_user_id,job_id,account_type,entry_type,amount_egp,idempotency_key,description)
  values
    (v_user,v_j.id,'earnings','delivery_earning',v_net,'marsoul:job:'||v_j.id::text||':courier-earning','85% courier share'),
    (v_user,v_j.id,'earnings','incentive',coalesce(v_incentive,4),'marsoul:job:'||v_j.id::text||':incentive','Admin-controlled completion incentive')
  on conflict(idempotency_key) do nothing;
  if p_collected_delivery_fee_egp>0 then
    insert into public.marsoul_courier_wallet_ledger
      (courier_user_id,job_id,account_type,entry_type,amount_egp,idempotency_key,description)
    values(v_user,v_j.id,'custody','custody_received',p_collected_delivery_fee_egp,
      'marsoul:job:'||v_j.id::text||':delivery-fee-cash','Delivery fee cash recorded at customer handoff')
    on conflict(idempotency_key) do nothing;
  end if;
  insert into public.marsoul_platform_wallet_ledger(job_id,entry_type,amount_egp,idempotency_key,description)
  values(v_j.id,'delivery_share',round(v_j.delivery_fee_egp*0.15,2),
    'marsoul:job:'||v_j.id::text||':platform-share','15% Maaref share')
  on conflict(idempotency_key) do nothing;
  insert into public.marsoul_delivery_events(job_id,assignment_id,actor_user_id,event_type,details)
  values(v_j.id,v_a.id,v_user,'customer_delivery_confirmed',
    jsonb_build_object('collected_delivery_fee_egp',p_collected_delivery_fee_egp));
  return jsonb_build_object('status','delivered','customer_confirmed',true,
    'collected_delivery_fee_egp',p_collected_delivery_fee_egp,'courier_earning_egp',v_net,
    'platform_share_egp',round(v_j.delivery_fee_egp*0.15,2));
end;
$$;

revoke all on function public.marsoul_customer_issue_delivery_code(uuid) from public,anon;
revoke all on function public.marsoul_customer_list_active_deliveries() from public,anon;
revoke all on function public.marsoul_courier_submit_delivery_proof(uuid,text,numeric) from public,anon;
grant execute on function public.marsoul_customer_issue_delivery_code(uuid) to authenticated;
grant execute on function public.marsoul_customer_list_active_deliveries() to authenticated;
grant execute on function public.marsoul_courier_submit_delivery_proof(uuid,text,numeric) to authenticated;
