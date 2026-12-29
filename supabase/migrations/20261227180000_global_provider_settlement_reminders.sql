-- Global provider settlement reminders.
-- Additive only. No production execution is performed by this repository change.
-- The generic obligation ledger is the common contract for all Maaref sectors.
-- Verified adapters currently cover bus-driver platform commission and posted
-- delivery-company platform fees. Other sectors must call the private registration
-- function from their own verified financial completion workflow; booking/order
-- prices are never treated as debt by inference.

create table if not exists public.provider_settlement_obligations (
  id uuid primary key default gen_random_uuid(),
  source_type text not null check (char_length(btrim(source_type)) between 2 and 80),
  source_id uuid not null,
  sector text not null check (char_length(btrim(sector)) between 2 and 80),
  provider_user_id uuid references auth.users(id) on delete restrict,
  provider_organization_id uuid references public.organizations(id) on delete restrict,
  amount_due_egp numeric(14,2) not null check (amount_due_egp > 0),
  amount_paid_egp numeric(14,2) not null default 0 check (amount_paid_egp >= 0),
  status text not null default 'due' check (status in ('due','paid','disputed','cancelled','not_due')),
  source_created_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (source_type, source_id),
  check (num_nonnulls(provider_user_id, provider_organization_id) = 1)
  -- Paid may exceed due when an older sector wallet has a historical overpayment; remaining is clamped to zero.
);
create index if not exists provider_settlement_obligations_due_idx
  on public.provider_settlement_obligations(status, updated_at)
  where status = 'due';
create index if not exists provider_settlement_obligations_provider_user_idx
  on public.provider_settlement_obligations(provider_user_id, status, created_at desc)
  where provider_user_id is not null;
create index if not exists provider_settlement_obligations_provider_org_idx
  on public.provider_settlement_obligations(provider_organization_id, status, created_at desc)
  where provider_organization_id is not null;

create table if not exists public.provider_settlement_payments (
  id uuid primary key default gen_random_uuid(),
  idempotency_key uuid not null default gen_random_uuid() unique,
  obligation_id uuid not null references public.provider_settlement_obligations(id) on delete restrict,
  amount_egp numeric(14,2) not null check (amount_egp > 0),
  payment_method text not null check (payment_method in ('cash','bank_transfer','wallet','other')),
  payment_reference text,
  recorded_by uuid not null references auth.users(id) on delete restrict,
  recorded_at timestamptz not null default now()
);
create index if not exists provider_settlement_payments_obligation_idx
  on public.provider_settlement_payments(obligation_id, recorded_at desc);

create table if not exists public.provider_settlement_reminder_events (
  id uuid primary key default gen_random_uuid(),
  obligation_id uuid not null references public.provider_settlement_obligations(id) on delete restrict,
  recipient_user_id uuid not null references auth.users(id) on delete cascade,
  reminder_date date not null,
  reminder_number smallint not null check (reminder_number between 1 and 4),
  scheduled_local_time time not null,
  notification_id uuid references public.maaref_notifications(id) on delete set null,
  created_at timestamptz not null default now(),
  unique (obligation_id, recipient_user_id, reminder_date, reminder_number)
);
create index if not exists provider_settlement_reminder_date_idx
  on public.provider_settlement_reminder_events(reminder_date, reminder_number);

alter table public.provider_settlement_obligations enable row level security;
alter table public.provider_settlement_payments enable row level security;
alter table public.provider_settlement_reminder_events enable row level security;
revoke all on public.provider_settlement_obligations,
  public.provider_settlement_payments,
  public.provider_settlement_reminder_events from public, anon, authenticated;

-- Private entry point reserved for trusted database-side sector adapters.
create or replace function private.register_provider_settlement_obligation(
  p_source_type text,
  p_source_id uuid,
  p_sector text,
  p_provider_user_id uuid,
  p_provider_organization_id uuid,
  p_amount_due_egp numeric,
  p_source_created_at timestamptz default now()
) returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare v_id uuid;
begin
  if nullif(btrim(coalesce(p_source_type,'')),'') is null
     or nullif(btrim(coalesce(p_sector,'')),'') is null
     or p_source_id is null
     or p_amount_due_egp is null or p_amount_due_egp <= 0
     or num_nonnulls(p_provider_user_id,p_provider_organization_id) <> 1 then
    raise exception 'Invalid provider settlement obligation';
  end if;

  insert into public.provider_settlement_obligations(
    source_type,source_id,sector,provider_user_id,provider_organization_id,
    amount_due_egp,source_created_at,status
  ) values (
    btrim(p_source_type),p_source_id,btrim(p_sector),p_provider_user_id,
    p_provider_organization_id,round(p_amount_due_egp,2),
    coalesce(p_source_created_at,now()),'due'
  )
  on conflict (source_type,source_id) do update set
    sector=excluded.sector,
    provider_user_id=excluded.provider_user_id,
    provider_organization_id=excluded.provider_organization_id,
    amount_due_egp=excluded.amount_due_egp,
    status=case
      when public.provider_settlement_obligations.status in ('disputed','cancelled','not_due') then public.provider_settlement_obligations.status
      when public.provider_settlement_obligations.amount_paid_egp >= excluded.amount_due_egp then 'paid'
      else 'due'
    end,
    updated_at=now()
  returning id into v_id;
  return v_id;
end;
$$;
revoke all on function private.register_provider_settlement_obligation(text,uuid,text,uuid,uuid,numeric,timestamptz)
  from public,anon,authenticated;

-- Bus-driver dues use the aggregate-gross commission formula in bus_driver_wallet_summary
-- and bus_admin_wallet_overview: completed trips + boarded bookings, less wallet payments.
create or replace function private.sync_bus_provider_settlement_obligations()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare v_count integer;
begin
  if to_regclass('public.bus_platform_settings') is null
     or to_regclass('public.bus_driver_wallet_payments') is null
     or to_regclass('public.bus_driver_profiles') is null
     or to_regclass('public.bus_trips') is null
     or to_regclass('public.bus_bookings') is null then
    return 0;
  end if;

  with balances as (
    select d.user_id,
      round(coalesce(sum(b.total_fare),0) * s.platform_commission_percent / 100,2)::numeric(14,2) as amount_due,
      (select coalesce(sum(p.amount_egp),0) from public.bus_driver_wallet_payments p where p.driver_id=d.user_id)::numeric(14,2) as bus_paid
    from public.bus_driver_profiles d
    cross join public.bus_platform_settings s
    left join public.bus_trips t on t.driver_id=d.user_id and t.status='completed'
    left join public.bus_bookings b on b.trip_id=t.id and b.status='boarded'
    where s.id=true and s.platform_commission_percent is not null
    group by d.user_id,s.platform_commission_percent
  ), upserted as (
    insert into public.provider_settlement_obligations(
      source_type,source_id,sector,provider_user_id,amount_due_egp,amount_paid_egp,status
    )
    select 'bus_driver_platform_commission',user_id,'bus',user_id,
      amount_due,bus_paid,
      case when bus_paid >= amount_due then 'paid' else 'due' end
    from balances
    where amount_due>0
    on conflict(source_type,source_id) do update set
      amount_due_egp=excluded.amount_due_egp,
      amount_paid_egp=excluded.amount_paid_egp,
      status=case
        when public.provider_settlement_obligations.status in ('disputed','cancelled') then public.provider_settlement_obligations.status
        when excluded.amount_paid_egp>=excluded.amount_due_egp then 'paid'
        else 'due'
      end,
      updated_at=now()
    returning id
  )
  select count(*) into v_count from upserted;
  return coalesce(v_count,0);
end;
$$;
revoke all on function private.sync_bus_provider_settlement_obligations() from public,anon,authenticated;

-- Any bus wallet receipt immediately refreshes the linked settlement balance.
create or replace function private.sync_bus_wallet_payment_settlement()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.sync_bus_provider_settlement_obligations();
  return new;
end;
$$;
revoke all on function private.sync_bus_wallet_payment_settlement() from public,anon,authenticated;
do $bus_wallet_trigger$
begin
  if to_regclass('public.bus_driver_wallet_payments') is not null then
    execute 'drop trigger if exists bus_wallet_payment_sync_provider_settlement on public.bus_driver_wallet_payments';
    execute 'create trigger bus_wallet_payment_sync_provider_settlement after insert on public.bus_driver_wallet_payments for each row execute function private.sync_bus_wallet_payment_settlement()';
  end if;
end;
$bus_wallet_trigger$;

-- Delivery-company platform fees become payable only after finance review posts them.
create or replace function private.sync_delivery_company_provider_obligation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare v_paid numeric(14,2);
begin
  if new.party_type <> 'platform' then return new; end if;

  if new.status='posted' and new.amount_egp>0 then
    perform private.register_provider_settlement_obligation(
      'delivery_company_platform_fee',new.id,'delivery_company',null,
      new.organization_id,new.amount_egp,new.created_at
    );
    select coalesce(sum(p.amount_egp),0) into v_paid
    from public.provider_settlement_payments p
    join public.provider_settlement_obligations o on o.id=p.obligation_id
    where o.source_type='delivery_company_platform_fee' and o.source_id=new.id;
    update public.provider_settlement_obligations
      set amount_paid_egp=v_paid,
          status=case when status in ('disputed','cancelled') then status
                      when v_paid>=amount_due_egp then 'paid' else 'due' end,
          updated_at=now()
    where source_type='delivery_company_platform_fee' and source_id=new.id;
  elsif new.status='disputed' then
    update public.provider_settlement_obligations
      set status='disputed',updated_at=now()
    where source_type='delivery_company_platform_fee' and source_id=new.id;
  elsif new.status='reversed' then
    update public.provider_settlement_obligations
      set status='cancelled',updated_at=now()
    where source_type='delivery_company_platform_fee' and source_id=new.id;
  else
    -- A fee returned to review or reduced to zero is not currently payable.
    -- If finance posts it again, the trusted adapter can reactivate it as due.
    update public.provider_settlement_obligations
      set status='not_due',updated_at=now()
    where source_type='delivery_company_platform_fee' and source_id=new.id;
  end if;
  return new;
end;
$$;
revoke all on function private.sync_delivery_company_provider_obligation() from public,anon,authenticated;
drop trigger if exists provider_settlement_delivery_company_ledger_sync on public.delivery_finance_ledger;
create trigger provider_settlement_delivery_company_ledger_sync
after insert or update of status,amount_egp on public.delivery_finance_ledger
for each row execute function private.sync_delivery_company_provider_obligation();

-- Backfill already-posted platform fees so the first Thursday run includes existing
-- reviewed obligations, without reinterpreting pending, disputed or reversed entries.
do $backfill$
declare v_row record;
begin
  for v_row in
    select l.id,l.organization_id,l.amount_egp,l.created_at
    from public.delivery_finance_ledger l
    where l.party_type='platform' and l.status='posted' and l.amount_egp>0
  loop
    perform private.register_provider_settlement_obligation(
      'delivery_company_platform_fee',v_row.id,'delivery_company',null,
      v_row.organization_id,v_row.amount_egp,v_row.created_at
    );
  end loop;
end;
$backfill$;

create or replace function public.admin_list_provider_settlement_obligations(
  p_status text default 'due',
  p_sector text default null
) returns table(
  obligation_id uuid,source_type text,source_id uuid,sector text,
  provider_user_id uuid,provider_organization_id uuid,provider_label text,provider_email text,
  amount_due_egp numeric,amount_paid_egp numeric,remaining_egp numeric,status text,
  source_created_at timestamptz,created_at timestamptz
)
language plpgsql security definer
set search_path = ''
as $$
begin
  if not private.has_platform_permission('finance.read') then
    raise exception 'Finance read permission required' using errcode='42501';
  end if;
  if coalesce(p_status,'all') not in ('all','due','paid','disputed','cancelled','not_due') then
    raise exception 'Invalid settlement status';
  end if;
  if p_sector is null or p_sector in ('all','bus') then
    perform private.sync_bus_provider_settlement_obligations();
  end if;
  return query
  select o.id,o.source_type,o.source_id,o.sector,o.provider_user_id,o.provider_organization_id,
    coalesce(org.name,profile.full_name,provider.email,'مقدم خدمة')::text,
    coalesce(provider.email,org_contact.email)::text,
    o.amount_due_egp,o.amount_paid_egp,greatest(o.amount_due_egp-o.amount_paid_egp,0)::numeric(14,2),
    o.status,o.source_created_at,o.created_at
  from public.provider_settlement_obligations o
  left join public.organizations org on org.id=o.provider_organization_id
  left join public.profiles profile on profile.id=o.provider_user_id
  left join auth.users provider on provider.id=o.provider_user_id
  left join lateral (
    select u.email from public.memberships m join auth.users u on u.id=m.user_id
    where m.organization_id=o.provider_organization_id
    order by case m.member_role when 'owner' then 0 when 'admin' then 1 when 'manager' then 2 else 3 end,m.created_at
    limit 1
  ) org_contact on true
  where (coalesce(p_status,'all')='all' or o.status=p_status)
    and (p_sector is null or p_sector='all' or o.sector=p_sector)
  order by case o.status when 'due' then 0 when 'disputed' then 1 when 'not_due' then 2 else 3 end,o.created_at desc
  limit 500;
end;
$$;
revoke all on function public.admin_list_provider_settlement_obligations(text,text) from public,anon;
grant execute on function public.admin_list_provider_settlement_obligations(text,text) to authenticated;
-- The platform owner records a payment only after receiving/verifying it.
-- This RPC does not initiate a charge or transfer.
create or replace function public.admin_record_provider_settlement_payment(
  p_obligation_id uuid,
  p_amount_egp numeric,
  p_payment_method text default 'cash',
  p_payment_reference text default null,
  p_idempotency_key uuid default null
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_ob public.provider_settlement_obligations%rowtype; v_existing public.provider_settlement_payments%rowtype; v_paid numeric(14,2); v_payment_id uuid;
begin
  if not private.has_platform_permission('finance.manage') then
    raise exception 'Finance management permission required' using errcode='42501';
  end if;
  if p_amount_egp is null or round(p_amount_egp,2)<=0
     or coalesce(p_payment_method,'') not in ('cash','bank_transfer','wallet','other')
     or p_idempotency_key is null then
    raise exception 'Invalid settlement payment';
  end if;
  select * into v_ob from public.provider_settlement_obligations
  where id=p_obligation_id for update;
  if not found then raise exception 'Settlement is not payable'; end if;

  -- A retry with the same key returns the original payment instead of posting twice.
  select * into v_existing from public.provider_settlement_payments
  where idempotency_key=p_idempotency_key;
  if found then
    if v_existing.obligation_id<>p_obligation_id
       or v_existing.amount_egp<>round(p_amount_egp,2)
       or v_existing.payment_method<>p_payment_method
       or coalesce(v_existing.payment_reference,'')<>coalesce(nullif(btrim(coalesce(p_payment_reference,'')),''),'') then
      raise exception 'Idempotency key was already used for a different payment';
    end if;
    select coalesce(sum(amount_egp),0) into v_paid
    from public.provider_settlement_payments where obligation_id=p_obligation_id;
    return jsonb_build_object('payment_id',v_existing.id,'amount_paid_egp',v_paid,
      'remaining_egp',greatest(v_ob.amount_due_egp-v_paid,0),
      'status',case when v_ob.status in ('disputed','cancelled','not_due') then v_ob.status
        when v_paid>=v_ob.amount_due_egp then 'paid' else 'due' end,
      'idempotent_replay',true);
  end if;
  if v_ob.source_type='bus_driver_platform_commission' then
    raise exception 'Bus driver payments must be recorded through the existing bus wallet workflow';
  end if;
  if v_ob.status in ('disputed','cancelled','paid','not_due') then
    raise exception 'Settlement is not payable';
  end if;
  if round(p_amount_egp,2) > v_ob.amount_due_egp-v_ob.amount_paid_egp then
    raise exception 'Payment exceeds the outstanding amount';
  end if;
  insert into public.provider_settlement_payments(
    idempotency_key,obligation_id,amount_egp,payment_method,payment_reference,recorded_by
  ) values (
    p_idempotency_key,p_obligation_id,round(p_amount_egp,2),p_payment_method,
    nullif(btrim(coalesce(p_payment_reference,'')),''),(select auth.uid())
  ) returning id into v_payment_id;
  select coalesce(sum(amount_egp),0) into v_paid
  from public.provider_settlement_payments where obligation_id=p_obligation_id;
  update public.provider_settlement_obligations
    set amount_paid_egp=v_paid,
        status=case when v_paid>=amount_due_egp then 'paid' else 'due' end,
        updated_at=now()
  where id=p_obligation_id;
  insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
  values((select auth.uid()),'provider_settlement_payment_recorded','provider_settlement_obligation',p_obligation_id,
    jsonb_build_object('payment_id',v_payment_id,'amount_egp',round(p_amount_egp,2),
      'payment_method',p_payment_method,'payment_reference',nullif(btrim(coalesce(p_payment_reference,'')),''),
      'amount_paid_total_egp',least(v_ob.amount_due_egp,v_paid),
      'remaining_egp',greatest(v_ob.amount_due_egp-v_paid,0)));
  return jsonb_build_object('payment_id',v_payment_id,'amount_paid_egp',v_paid,
    'remaining_egp',greatest(v_ob.amount_due_egp-v_paid,0),
    'status',case when v_paid>=v_ob.amount_due_egp then 'paid' else 'due' end,
    'idempotent_replay',false);
end;
$$;
revoke all on function public.admin_record_provider_settlement_payment(uuid,numeric,text,text,uuid) from public,anon;
grant execute on function public.admin_record_provider_settlement_payment(uuid,numeric,text,text,uuid) to authenticated;


-- A provider can open a payment-support case only for their own obligation.
-- The case is created through the existing support router, then linked atomically.
create or replace function public.create_provider_settlement_support_case(
  p_obligation_id uuid,
  p_message text
) returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ob public.provider_settlement_obligations%rowtype;
  v_sector text;
  v_case_id uuid;
begin
  if (select auth.uid()) is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  if char_length(trim(coalesce(p_message,''))) not between 1 and 4000 then
    raise exception 'اكتب تفاصيل طلبك للدعم';
  end if;
  select * into v_ob from public.provider_settlement_obligations
  where id=p_obligation_id for share;
  if not found or v_ob.status='cancelled' then
    raise exception 'التسوية غير متاحة';
  end if;
  if not (
    v_ob.provider_user_id=(select auth.uid())
    or (v_ob.provider_organization_id is not null
        and private.has_org_role(v_ob.provider_organization_id,array['owner','admin','manager']))
  ) then
    raise exception 'لا يمكنك فتح تذكرة بشأن مديونية تخص مقدم خدمة آخر' using errcode='42501';
  end if;

  v_sector := case
    when v_ob.sector in ('bus','courier','delivery_company','restaurant','professional','workshop','company','factory','supplier','contractor','platform')
      then v_ob.sector
    when v_ob.sector in ('education','sports','fields','bookings','hotel','hall')
      then 'company'
    else 'professional'
  end;
  v_case_id := public.create_support_case(
    v_sector,'payment','استفسار بشأن مديونية التسوية',
    trim(p_message),null,null,'normal'
  );
  update public.support_cases
    set related_entity_type='provider_settlement_obligation',
        related_entity_id=p_obligation_id,
        updated_at=now()
  where id=v_case_id and requester_user_id=(select auth.uid());
  if not found then raise exception 'تعذر ربط تذكرة الدعم بطلب التسوية'; end if;
  return v_case_id;
end;
$$;
revoke all on function public.create_provider_settlement_support_case(uuid,text) from public,anon;
grant execute on function public.create_provider_settlement_support_case(uuid,text) to authenticated;

-- Expose a safe settlement reference in the support console.
create or replace function public.support_get_case_context(p_case_id uuid)
returns table(related_entity_type text,related_entity_id uuid,related_label text,related_status text)
language plpgsql stable security definer set search_path=''
as $$
declare v_case public.support_cases%rowtype;v_manager boolean;
begin
 select * into v_case from public.support_cases where id=p_case_id;
 if not found then raise exception 'Support case not found';end if;
 v_manager:=public.admin_check_platform_permission('support.manage');
 if auth.uid() is null or (auth.uid() is distinct from v_case.requester_user_id and auth.uid() is distinct from v_case.assigned_to and not v_manager) then
  raise exception 'Not authorized to view this support case' using errcode='42501';
 end if;
 if v_case.related_entity_type='service_request' then
  return query select 'service_request'::text,sr.id,coalesce(sr.title,'طلب خدمة'),sr.status::text from public.service_requests sr where sr.id=v_case.related_entity_id;
 elsif v_case.related_entity_type='bus_booking' then
  return query select 'bus_booking'::text,b.id,concat('حجز باص: ',coalesce(b.pickup_label,'ركوب'),' ← ',coalesce(b.dropoff_label,'الوجهة')),b.status::text from public.bus_bookings b where b.id=v_case.related_entity_id;
 elsif v_case.related_entity_type='provider_settlement_obligation' then
  return query select 'provider_settlement_obligation'::text,o.id,'مديونية معارف · المتبقي '||to_char(greatest(o.amount_due_egp-o.amount_paid_egp,0),'FM999999990.00')||' جنيه',o.status from public.provider_settlement_obligations o where o.id=v_case.related_entity_id;
 else
  return query select null::text,null::uuid,null::text,null::text;
 end if;
end $$;
revoke all on function public.support_get_case_context(uuid) from public,anon;
grant execute on function public.support_get_case_context(uuid) to authenticated;
-- Thursday worker, Africa/Cairo: 11:00 / 15:00 / 19:00 / 23:00.
-- Unique event identity protects retries and repeated cron invocations.
create or replace function private.process_provider_settlement_reminders(p_now timestamptz default now())
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_local timestamp := timezone('Africa/Cairo',coalesce(p_now,now()));
  v_date date := v_local::date;
  v_time time := v_local::time;
  v_slot time;
  v_number smallint;
  v_ob record;
  v_user uuid;
  v_event uuid;
  v_notification uuid;
  v_count integer := 0;
  v_target text;
  v_remaining numeric(14,2);
begin
  if extract(dow from v_local)::integer <> 4 then return 0; end if;
  perform private.sync_bus_provider_settlement_obligations();

  for v_ob in
    select o.* from public.provider_settlement_obligations o
    where o.status='due' and o.amount_due_egp>o.amount_paid_egp
    order by o.created_at,o.id
    for update skip locked
  loop
    v_remaining := round(v_ob.amount_due_egp-v_ob.amount_paid_egp,2);
    v_target := case
      when v_ob.sector='bus' then 'bus.html?open_support=1&settlement_id='||v_ob.id::text
      when v_ob.sector='courier' then 'courier.html?open_support=1&settlement_id='||v_ob.id::text
      else 'provider.html?open_support=1&settlement_id='||v_ob.id::text
    end;

    for v_user in
      select v_ob.provider_user_id where v_ob.provider_user_id is not null
      union
      select m.user_id from public.memberships m
      where v_ob.provider_organization_id is not null
        and m.organization_id=v_ob.provider_organization_id
        and m.user_id is not null
        and m.member_role in ('owner','admin','manager')
    loop
      for v_number,v_slot in
        select x.n,x.t from (values
          (1::smallint,time '11:00'),
          (2::smallint,time '15:00'),
          (3::smallint,time '19:00'),
          (4::smallint,time '23:00')
        ) as x(n,t)
      loop
        if v_time >= v_slot and v_time < v_slot + interval '5 minutes' then
          insert into public.provider_settlement_reminder_events(
            obligation_id,recipient_user_id,reminder_date,reminder_number,scheduled_local_time
          ) values(v_ob.id,v_user,v_date,v_number,v_slot)
          on conflict do nothing returning id into v_event;

          if v_event is not null then
            v_notification := private.queue_maaref_notification(
              v_user,
              'provider-settlement-reminder:'||v_ob.id::text||':'||v_date::text||':'||v_number::text,
              'system',
              'تذكير بسداد مديونية معارف ('||v_number::text||'/4)',
              'المبلغ المتبقي المستحق: '||to_char(v_remaining,'FM999999990.00')||' جنيه. يمكنك التواصل مع الدعم بخصوص الدفع.',
              v_target,
              jsonb_build_object(
                'action_label','التواصل مع الدعم بشأن الدفع',
                'action_type','provider_settlement_support',
                'settlement_obligation_id',v_ob.id,
                'reminder_number',v_number,
                'remaining_egp',v_remaining,
                'sector',v_ob.sector
              )
            );
            update public.provider_settlement_reminder_events
              set notification_id=v_notification where id=v_event;
            v_count := v_count+1;
          end if;
          v_event := null;
        end if;
      end loop;
    end loop;
  end loop;
  return v_count;
end;
$$;
revoke all on function private.process_provider_settlement_reminders(timestamptz) from public,anon,authenticated;

do $$
begin
  if not exists (
    select 1 from cron.job where jobname='maaref-provider-settlement-reminders-every-minute'
  ) then
    perform cron.schedule(
      'maaref-provider-settlement-reminders-every-minute',
      '* * * * *',
      'select private.process_provider_settlement_reminders();'
    );
  end if;
end;
$$;

comment on table public.provider_settlement_obligations is
  'Canonical payable obligations for all Maaref sectors. Trusted sector adapters register only verified dues.';
comment on function private.process_provider_settlement_reminders(timestamptz) is
  'Queues four idempotent Thursday reminders in Africa/Cairo at 11:00, 15:00, 19:00 and 23:00 for outstanding, undisputed obligations.';
