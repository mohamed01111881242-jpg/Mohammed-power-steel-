-- Support-selected partner courier assistance for high-value Marsoul jobs.
-- The partner never replaces the primary courier. Addresses are hidden until
-- customer approval, partner acceptance, and verified payment reconciliation.
create table public.marsoul_partner_assists (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null references public.marsoul_jobs(id) on delete restrict,
  primary_assignment_id uuid not null references public.marsoul_delivery_assignments(id) on delete restrict,
  partner_courier_user_id uuid not null references public.marsoul_courier_profiles(user_id) on delete restrict,
  selected_by uuid not null references auth.users(id),
  compensation_egp numeric(12,2) not null check (compensation_egp > 0),
  customer_approved_at timestamptz,
  partner_accepted_at timestamptz,
  payment_status text not null default 'not_due'
    check (payment_status in ('not_due','pending','paid','failed')),
  payment_reference text,
  payment_verified_by uuid references auth.users(id),
  payment_verified_at timestamptz,
  status text not null default 'awaiting_customer_approval'
    check (status in ('awaiting_customer_approval','awaiting_partner_response','payment_required','active','declined','cancelled','expired','completed')),
  partner_completed_at timestamptz,
  expires_at timestamptz not null default (now()+interval '30 minutes'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((payment_status='paid')=(payment_verified_at is not null)),
  check (payment_status<>'paid' or length(trim(coalesce(payment_reference,'')))>=4)
);
create unique index marsoul_one_open_partner_assist_per_job
  on public.marsoul_partner_assists(job_id)
  where status in ('awaiting_customer_approval','awaiting_partner_response','payment_required','active');
create index marsoul_partner_assists_courier_inbox
  on public.marsoul_partner_assists(partner_courier_user_id,status,created_at desc);
alter table public.marsoul_partner_assists enable row level security;
revoke all on public.marsoul_partner_assists from anon,authenticated;

create or replace function public.marsoul_admin_create_partner_assist(
  p_job_id uuid,p_partner_courier_user_id uuid,p_compensation_egp numeric
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare
  v_user uuid := (select auth.uid());
  v_primary public.marsoul_delivery_assignments%rowtype;
  v_partner public.marsoul_courier_profiles%rowtype;
  v_assist uuid;
begin
  if not coalesce((select private.is_platform_admin()),false) then
    raise exception 'Platform administrator access required' using errcode='42501';
  end if;
  if p_compensation_egp is null or p_compensation_egp<=0 then
    raise exception 'يجب تحديد تعويض موجب للشريك';
  end if;
  perform 1 from public.marsoul_jobs where id=p_job_id for update;
  if not found then raise exception 'مهمة مرسول غير موجودة'; end if;
  update public.marsoul_partner_assists set status='expired',updated_at=now()
    where job_id=p_job_id and status in ('awaiting_customer_approval','awaiting_partner_response','payment_required')
      and expires_at<=now();
  select * into v_primary from public.marsoul_delivery_assignments
    where job_id=p_job_id and status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')
    order by accepted_at nulls last,offered_at limit 1 for update;
  if v_primary.id is null then raise exception 'لا يمكن إضافة شريك قبل وجود مندوب أساسي مقبول'; end if;
  select * into v_partner from public.marsoul_courier_profiles
    where user_id=p_partner_courier_user_id and approval_status='approved' for update;
  if v_partner.user_id is null or v_partner.user_id=v_primary.courier_user_id then
    raise exception 'اختر شريكًا آخر معتمدًا غير المندوب الأساسي';
  end if;
  if not exists(select 1 from public.marsoul_courier_presence p
    where p.courier_user_id=v_partner.user_id and p.is_available
      and p.location_permission='granted' and p.last_seen_at>now()-interval '90 seconds') then
    raise exception 'الشريك المختار غير متاح أو لم يحدّث موقعه مؤخرًا';
  end if;
  if
    (select count(*) from public.marsoul_delivery_assignments a
      where a.courier_user_id=v_partner.user_id
        and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer'))
    +
    (select count(*) from public.marsoul_partner_assists a
      where a.partner_courier_user_id=v_partner.user_id
        and a.status in ('awaiting_partner_response','payment_required','active')
        and a.expires_at>now())>=2 then
    raise exception 'الشريك لديه الحد الأقصى من المهام النشطة';
  end if;
  insert into public.marsoul_partner_assists(
    job_id,primary_assignment_id,partner_courier_user_id,selected_by,compensation_egp
  ) values(p_job_id,v_primary.id,v_partner.user_id,v_user,round(p_compensation_egp,2))
  returning id into v_assist;
  insert into public.marsoul_delivery_events(job_id,assignment_id,actor_user_id,event_type,details)
  values(p_job_id,v_primary.id,v_user,'partner_assist_selected',
    jsonb_build_object('partner_assist_id',v_assist,'compensation_egp',round(p_compensation_egp,2),
      'partner_courier_user_id',v_partner.user_id,'addresses_hidden',true));
  return jsonb_build_object('assist_id',v_assist,'status','awaiting_customer_approval',
    'compensation_egp',round(p_compensation_egp,2),'addresses_released',false);
end;
$$;

create or replace function public.marsoul_customer_list_partner_assists()
returns table(assist_id uuid,job_id uuid,status text,compensation_egp numeric,
  payment_status text,partner_name text,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
begin
  return query
  select a.id,a.job_id,a.status,a.compensation_egp,a.payment_status,p.display_name,a.created_at
  from public.marsoul_partner_assists a
  join public.marsoul_jobs j on j.id=a.job_id
  join public.marsoul_courier_profiles p on p.user_id=a.partner_courier_user_id
  where j.customer_user_id=(select auth.uid())
  order by a.created_at desc;
end;
$$;

create or replace function public.marsoul_customer_review_partner_assist(
  p_assist_id uuid,p_decision text
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=(select auth.uid()); v_a public.marsoul_partner_assists%rowtype;
begin
  if p_decision not in ('approved','rejected') then raise exception 'قرار غير صالح'; end if;
  select a.* into v_a from public.marsoul_partner_assists a
    join public.marsoul_jobs j on j.id=a.job_id
    where a.id=p_assist_id and j.customer_user_id=v_user for update of a;
  if v_a.id is null or v_a.status<>'awaiting_customer_approval' or v_a.expires_at<=now() then
    raise exception 'طلب الشريك لم يعد متاحًا';
  end if;
  if p_decision='approved' then
    update public.marsoul_partner_assists set status='awaiting_partner_response',
      customer_approved_at=now(),updated_at=now() where id=v_a.id;
  else
    update public.marsoul_partner_assists set status='cancelled',updated_at=now() where id=v_a.id;
  end if;
  insert into public.marsoul_delivery_events(job_id,assignment_id,actor_user_id,event_type,details)
  values(v_a.job_id,v_a.primary_assignment_id,v_user,'partner_assist_customer_decision',
    jsonb_build_object('assist_id',v_a.id,'decision',p_decision,'compensation_egp',v_a.compensation_egp));
  return jsonb_build_object('assist_id',v_a.id,'status',
    case when p_decision='approved' then 'awaiting_partner_response' else 'cancelled' end);
end;
$$;

create or replace function public.marsoul_partner_list_assists()
returns table(assist_id uuid,job_id uuid,status text,compensation_egp numeric,
  pickup_city text,dropoff_city text,expires_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
begin
  return query
  select a.id,a.job_id,a.status,a.compensation_egp,j.pickup_city,j.dropoff_city,a.expires_at
  from public.marsoul_partner_assists a
  join public.marsoul_jobs j on j.id=a.job_id
  where a.partner_courier_user_id=(select auth.uid())
    and a.status in ('awaiting_partner_response','payment_required','active')
  order by a.created_at desc;
end;
$$;

create or replace function public.marsoul_partner_respond_to_assist(
  p_assist_id uuid,p_accept boolean
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=(select auth.uid()); v_a public.marsoul_partner_assists%rowtype;
begin
  select * into v_a from public.marsoul_partner_assists
    where id=p_assist_id and partner_courier_user_id=v_user for update;
  if v_a.id is null or v_a.status<>'awaiting_partner_response' or v_a.expires_at<=now() then
    raise exception 'دعوة الشريك غير متاحة أو انتهت صلاحيتها';
  end if;
  if p_accept then
    update public.marsoul_partner_assists set status='payment_required',
      payment_status='pending',partner_accepted_at=now(),updated_at=now() where id=v_a.id;
  else
    update public.marsoul_partner_assists set status='declined',updated_at=now() where id=v_a.id;
  end if;
  insert into public.marsoul_delivery_events(job_id,assignment_id,actor_user_id,event_type,details)
  values(v_a.job_id,v_a.primary_assignment_id,v_user,'partner_assist_partner_decision',
    jsonb_build_object('assist_id',v_a.id,'accepted',p_accept,'addresses_hidden',true));
  return jsonb_build_object('assist_id',v_a.id,
    'status',case when p_accept then 'payment_required' else 'declined' end,
    'addresses_released',false);
end;
$$;

-- This is a manual reconciliation checkpoint, not a payment gateway.
-- The platform admin must verify an external payment before releasing addresses.
create or replace function public.marsoul_admin_confirm_partner_assist_payment(
  p_assist_id uuid,p_payment_reference text
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=(select auth.uid()); v_a public.marsoul_partner_assists%rowtype;
begin
  if not coalesce((select private.is_platform_admin()),false) then
    raise exception 'Platform administrator access required' using errcode='42501';
  end if;
  if length(trim(coalesce(p_payment_reference,'')))<4 then
    raise exception 'أدخل مرجع التحصيل الذي تم التحقق منه';
  end if;
  select * into v_a from public.marsoul_partner_assists where id=p_assist_id for update;
  if v_a.id is null or v_a.status<>'payment_required' or v_a.payment_status<>'pending'
     or v_a.customer_approved_at is null or v_a.partner_accepted_at is null
     or v_a.expires_at<=now() then
    raise exception 'لا يمكن تأكيد الدفع قبل موافقة العميل وقبول الشريك';
  end if;
  update public.marsoul_partner_assists set status='active',payment_status='paid',
    payment_reference=left(trim(p_payment_reference),120),payment_verified_by=v_user,
    payment_verified_at=now(),updated_at=now() where id=v_a.id;
  insert into public.marsoul_delivery_events(job_id,assignment_id,actor_user_id,event_type,details)
  values(v_a.job_id,v_a.primary_assignment_id,v_user,'partner_assist_payment_verified',
    jsonb_build_object('assist_id',v_a.id,'compensation_egp',v_a.compensation_egp,
      'payment_reference',left(trim(p_payment_reference),120)));
  return jsonb_build_object('assist_id',v_a.id,'status','active','payment_status','paid');
end;
$$;

create or replace function public.marsoul_partner_get_assist_details(p_assist_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_a public.marsoul_partner_assists%rowtype; v_j public.marsoul_jobs%rowtype;
begin
  select * into v_a from public.marsoul_partner_assists
    where id=p_assist_id and partner_courier_user_id=(select auth.uid());
  if v_a.id is null or v_a.status<>'active' or v_a.payment_status<>'paid' then
    raise exception 'بيانات العناوين لا تظهر إلا بعد قبولك والتحقق من دفع العميل للتعويض' using errcode='42501';
  end if;
  select * into v_j from public.marsoul_jobs where id=v_a.job_id;
  return jsonb_build_object('assist_id',v_a.id,'job_id',v_j.id,
    'pickup_city',v_j.pickup_city,'pickup_address',v_j.pickup_address,
    'dropoff_city',v_j.dropoff_city,'dropoff_address',v_j.dropoff_address,
    'compensation_egp',v_a.compensation_egp,'primary_assignment_id',v_a.primary_assignment_id,
    'role','assistant_only');
end;
$$;

create or replace function public.marsoul_partner_complete_assist(p_assist_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_a public.marsoul_partner_assists%rowtype;
begin
  update public.marsoul_partner_assists set status='completed',partner_completed_at=now(),updated_at=now()
  where id=p_assist_id and partner_courier_user_id=(select auth.uid())
    and status='active' and payment_status='paid'
  returning * into v_a;
  if v_a.id is null then raise exception 'المساعدة غير نشطة أو غير مسندة إليك'; end if;
  insert into public.marsoul_delivery_events(job_id,assignment_id,actor_user_id,event_type,details)
  values(v_a.job_id,v_a.primary_assignment_id,(select auth.uid()),'partner_assist_completed',
    jsonb_build_object('assist_id',v_a.id,'primary_assignment_unchanged',true));
  return jsonb_build_object('assist_id',v_a.id,'status','completed','primary_assignment_unchanged',true);
end;
$$;

create or replace function public.marsoul_admin_list_partner_assists()
returns table(assist_id uuid,job_id uuid,partner_courier_user_id uuid,partner_name text,
  compensation_egp numeric,status text,payment_status text,payment_reference text,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
begin
  if not coalesce((select private.is_platform_admin()),false) then
    raise exception 'Platform administrator access required' using errcode='42501';
  end if;
  return query select a.id,a.job_id,a.partner_courier_user_id,p.display_name,a.compensation_egp,
    a.status,a.payment_status,a.payment_reference,a.created_at
  from public.marsoul_partner_assists a
  join public.marsoul_courier_profiles p on p.user_id=a.partner_courier_user_id
  order by a.created_at desc limit 200;
end;
$$;

revoke all on function public.marsoul_admin_create_partner_assist(uuid,uuid,numeric) from public,anon;
revoke all on function public.marsoul_customer_list_partner_assists() from public,anon;
revoke all on function public.marsoul_customer_review_partner_assist(uuid,text) from public,anon;
revoke all on function public.marsoul_partner_list_assists() from public,anon;
revoke all on function public.marsoul_partner_respond_to_assist(uuid,boolean) from public,anon;
revoke all on function public.marsoul_admin_confirm_partner_assist_payment(uuid,text) from public,anon;
revoke all on function public.marsoul_partner_get_assist_details(uuid) from public,anon;
revoke all on function public.marsoul_partner_complete_assist(uuid) from public,anon;
revoke all on function public.marsoul_admin_list_partner_assists() from public,anon;
grant execute on function public.marsoul_admin_create_partner_assist(uuid,uuid,numeric) to authenticated;
grant execute on function public.marsoul_customer_list_partner_assists() to authenticated;
grant execute on function public.marsoul_customer_review_partner_assist(uuid,text) to authenticated;
grant execute on function public.marsoul_partner_list_assists() to authenticated;
grant execute on function public.marsoul_partner_respond_to_assist(uuid,boolean) to authenticated;
grant execute on function public.marsoul_admin_confirm_partner_assist_payment(uuid,text) to authenticated;
grant execute on function public.marsoul_partner_get_assist_details(uuid) to authenticated;
grant execute on function public.marsoul_partner_complete_assist(uuid) to authenticated;
grant execute on function public.marsoul_admin_list_partner_assists() to authenticated;
