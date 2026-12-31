-- Harden COD remittance: require the exact per-job custody and collection ledger trail.
-- This prevents one job's aggregate courier balances from being used to close another job.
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
  v_job_custody_received numeric(12,2);
  v_job_collection_due numeric(12,2);
  v_job_restaurant_payment numeric(12,2);
  v_job_custody_returned numeric(12,2);
  v_job_collection_remitted numeric(12,2);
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
  if v_job.restaurant_paid_at is null or v_job.restaurant_paid_by is null then
    raise exception 'لا يوجد إثبات دفع للمطعم من عهدة المندوب لهذا الطلب';
  end if;

  select courier_user_id into v_courier
  from public.marsoul_delivery_assignments
  where job_id=v_job.id and status='delivered'
  order by delivered_at desc limit 1;
  if v_courier is null then raise exception 'تعذر تحديد المندوب المنفذ'; end if;

  perform 1 from public.marsoul_courier_profiles where user_id=v_courier for update;

  -- Validate this job's own ledger entries, not merely the courier's global balances.
  select
    coalesce(sum(amount_egp) filter (
      where account_type='custody' and entry_type='custody_received'
        and idempotency_key='marsoul:job:'||v_job.id::text||':cod-cash'
    ),0),
    coalesce(sum(amount_egp) filter (
      where account_type='collection_due' and entry_type='collection_due'
        and idempotency_key='marsoul:job:'||v_job.id::text||':restaurant-remittance-due'
    ),0),
    coalesce(sum(amount_egp) filter (
      where account_type='custody' and entry_type='restaurant_payment'
        and idempotency_key='marsoul:job:'||v_job.id::text||':restaurant-payment'
    ),0),
    coalesce(sum(amount_egp) filter (
      where account_type='custody' and entry_type='custody_returned'
        and idempotency_key='marsoul:job:'||v_job.id::text||':cod-custody-remitted'
    ),0),
    coalesce(sum(amount_egp) filter (
      where account_type='collection_due' and entry_type='collection_remitted'
        and idempotency_key='marsoul:job:'||v_job.id::text||':cod-remittance-closed'
    ),0)
  into v_job_custody_received,v_job_collection_due,v_job_restaurant_payment,
       v_job_custody_returned,v_job_collection_remitted
  from public.marsoul_courier_wallet_ledger
  where courier_user_id=v_courier and job_id=v_job.id;

  if v_job_custody_received<>v_job.cod_order_total_egp
     or v_job_collection_due<>v_job.cod_order_total_egp
     or v_job_restaurant_payment<>-v_job.cod_order_total_egp
     or v_job_custody_returned<>0
     or v_job_collection_remitted<>0 then
    raise exception 'قيود العهدة والتحصيل الخاصة بهذا الطلب غير مكتملة أو غير متطابقة؛ لم يتم إغلاق المديونية';
  end if;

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

revoke all on function public.marsoul_restaurant_confirm_cod_remittance(uuid) from public,anon;
grant execute on function public.marsoul_restaurant_confirm_cod_remittance(uuid) to authenticated;
