-- Ensure every in-app notification also enters the background delivery queue.
-- This covers legacy/direct inserts in bus, admin, city-service and support workflows.
create or replace function private.enqueue_maaref_notification_delivery_jobs()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.maaref_notification_jobs(notification_id,user_id,channel)
  values (new.id,new.user_id,'push'),(new.id,new.user_id,'whatsapp')
  on conflict (notification_id,channel) do nothing;
  return new;
end;
$$;

revoke all on function private.enqueue_maaref_notification_delivery_jobs() from public, anon, authenticated;
drop trigger if exists maaref_enqueue_notification_delivery_jobs on public.maaref_notifications;
create trigger maaref_enqueue_notification_delivery_jobs
after insert on public.maaref_notifications
for each row execute function private.enqueue_maaref_notification_delivery_jobs();

-- A targeted food order must alert the selected restaurant, even though it is not a public marketplace request.
create or replace function private.notify_maaref_targeted_restaurant_food_order()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid;
begin
  if new.request_type <> 'food_order' or new.targeted_provider_organization_id is null then
    return new;
  end if;

  for v_user_id in
    select distinct m.user_id
    from public.memberships m
    where m.organization_id = new.targeted_provider_organization_id
      and m.user_id is not null
  loop
    perform private.queue_maaref_notification(
      v_user_id,
      'restaurant-food-order:' || new.id::text,
      'delivery',
      'طلب طعام جديد وصل للمطعم',
      left(coalesce(new.title,'طلب طعام جديد') || case when nullif(trim(coalesce(new.city,'')),'') is not null then ' · ' || trim(new.city) else '' end,220),
      'provider.html#requests',
      jsonb_build_object('request_id',new.id,'request_type',new.request_type,'restaurant_organization_id',new.targeted_provider_organization_id)
    );
  end loop;
  return new;
end;
$$;

revoke all on function private.notify_maaref_targeted_restaurant_food_order() from public, anon, authenticated;
drop trigger if exists maaref_notify_targeted_restaurant_food_order on public.service_requests;
create trigger maaref_notify_targeted_restaurant_food_order
after insert on public.service_requests
for each row execute function private.notify_maaref_targeted_restaurant_food_order();

-- Notify the customer when the restaurant confirms, starts preparing, or marks an order ready.
create or replace function private.notify_maaref_customer_restaurant_order_stage()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_customer_id uuid;
  v_title text;
  v_stage text;
begin
  if tg_op = 'UPDATE' and new.status is not distinct from old.status then
    return new;
  end if;
  if new.status not in ('confirmed','preparing','ready') then
    return new;
  end if;

  select r.created_by,r.title
    into v_customer_id,v_title
  from public.service_requests r
  where r.id = new.request_id;

  if v_customer_id is null then
    return new;
  end if;

  v_stage := case new.status
    when 'confirmed' then 'المطعم أكد طلبك'
    when 'preparing' then 'المطعم بدأ تجهيز طلبك'
    when 'ready' then 'طلبك جاهز للاستلام'
  end;

  perform private.queue_maaref_notification(
    v_customer_id,
    'restaurant-order-stage:' || new.request_id::text || ':' || new.status || ':' || extract(epoch from coalesce(new.updated_at,now()))::bigint,
    'delivery',
    v_stage,
    left(coalesce(v_title,'طلب المطعم') || ' · افتح معارف لمتابعة التفاصيل.',220),
    'customer.html#my-requests',
    jsonb_build_object('request_id',new.request_id,'restaurant_organization_id',new.restaurant_organization_id,'status',new.status)
  );
  return new;
end;
$$;

revoke all on function private.notify_maaref_customer_restaurant_order_stage() from public, anon, authenticated;
drop trigger if exists maaref_notify_customer_restaurant_order_stage on public.restaurant_order_operations;
create trigger maaref_notify_customer_restaurant_order_stage
after insert or update of status on public.restaurant_order_operations
for each row execute function private.notify_maaref_customer_restaurant_order_stage();

-- Keep the Maaref Ambassador informed about referral progress and commission settlement.
create or replace function private.notify_maaref_ambassador_referral_progress()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid;
  v_title text;
  v_body text;
begin
  if tg_op = 'UPDATE' and new.status is not distinct from old.status then
    return new;
  end if;

  select a.user_id into v_user_id
  from public.maaref_ambassadors a
  where a.id = new.ambassador_id
    and a.status = 'active';

  if v_user_id is null then
    return new;
  end if;

  v_title := case new.status
    when 'clicked' then 'تم تسجيل زيارة عبر رابط سفيرك'
    when 'registered' then 'إحالة جديدة سجلت في معارف'
    when 'qualified' then 'إحالتك أصبحت مؤهلة'
    when 'converted' then 'إحالتك تحولت إلى عميل فعّال'
    when 'invalid' then 'تم تحديث حالة إحالتك'
    else 'تحديث جديد في إحالاتك'
  end;
  v_body := case new.status
    when 'clicked' then 'تم تسجيل زيارة جديدة على رابط الإحالة الخاص بك.'
    when 'registered' then 'تم تسجيل مستخدم جديد باستخدام كود الإحالة الخاص بك.'
    when 'qualified' then 'تم اعتماد الإحالة كإحالة مؤهلة.'
    when 'converted' then 'تم تسجيل تحويل جديد لإحالتك.'
    when 'invalid' then 'تم وضع علامة مراجعة على إحالة. راجع الإدارة للتفاصيل.'
    else 'تم تحديث حالة إحالة من إحالاتك.'
  end;

  perform private.queue_maaref_notification(
    v_user_id,
    'ambassador-referral:' || new.id::text || ':' || new.status,
    'system',
    v_title,
    v_body,
    'customer.html',
    jsonb_build_object('referral_id',new.id,'status',new.status,'source',new.source)
  );
  return new;
end;
$$;

revoke all on function private.notify_maaref_ambassador_referral_progress() from public, anon, authenticated;
drop trigger if exists maaref_notify_ambassador_referral_insert on public.maaref_ambassador_referrals;
create trigger maaref_notify_ambassador_referral_insert
after insert on public.maaref_ambassador_referrals
for each row execute function private.notify_maaref_ambassador_referral_progress();
drop trigger if exists maaref_notify_ambassador_referral_status on public.maaref_ambassador_referrals;
create trigger maaref_notify_ambassador_referral_status
after update of status on public.maaref_ambassador_referrals
for each row execute function private.notify_maaref_ambassador_referral_progress();

create or replace function private.notify_maaref_ambassador_commission()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid;
  v_title text;
  v_body text;
begin
  if tg_op = 'UPDATE' and new.status is not distinct from old.status then
    return new;
  end if;

  select a.user_id into v_user_id
  from public.maaref_ambassadors a
  where a.id = new.ambassador_id
    and a.status = 'active';

  if v_user_id is null then
    return new;
  end if;

  v_title := case new.status
    when 'pending' then 'تم تسجيل عمولة جديدة لك'
    when 'approved' then 'تم اعتماد عمولتك'
    when 'paid' then 'تم صرف عمولتك'
    when 'reversed' then 'تمت مراجعة عمولة مسجلة'
    else 'تحديث في عمولاتك'
  end;
  v_body := 'قيمة العمولة: ' || coalesce(new.amount_egp,0)::text || ' جنيه.';

  perform private.queue_maaref_notification(
    v_user_id,
    'ambassador-commission:' || new.id::text || ':' || new.status,
    'system',
    v_title,
    v_body,
    'customer.html',
    jsonb_build_object('commission_id',new.id,'status',new.status,'amount_egp',new.amount_egp)
  );
  return new;
end;
$$;

revoke all on function private.notify_maaref_ambassador_commission() from public, anon, authenticated;
drop trigger if exists maaref_notify_ambassador_commission_insert on public.maaref_ambassador_commissions;
create trigger maaref_notify_ambassador_commission_insert
after insert on public.maaref_ambassador_commissions
for each row execute function private.notify_maaref_ambassador_commission();
drop trigger if exists maaref_notify_ambassador_commission_status on public.maaref_ambassador_commissions;
create trigger maaref_notify_ambassador_commission_status
after update of status on public.maaref_ambassador_commissions
for each row execute function private.notify_maaref_ambassador_commission();
