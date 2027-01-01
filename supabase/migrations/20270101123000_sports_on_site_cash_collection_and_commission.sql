-- On-site cash collection at the facility, with Maaref commission receivable.
-- The customer pays the facility manager directly; no online payment provider is used.
create table if not exists public.sports_facility_commission_settings (
  facility_id uuid primary key references public.sports_facilities(id) on delete restrict,
  commission_rate numeric(5,2) not null default 0 check (commission_rate between 0 and 100),
  updated_by uuid references auth.users(id) on delete restrict,
  updated_at timestamptz not null default now()
);
create table if not exists public.sports_booking_collections (
  booking_id uuid primary key references public.sports_bookings(id) on delete restrict,
  facility_id uuid not null references public.sports_facilities(id) on delete restrict,
  gross_amount numeric(10,2) not null check (gross_amount > 0),
  commission_rate numeric(5,2) not null check (commission_rate between 0 and 100),
  commission_due numeric(10,2) not null check (commission_due >= 0),
  collected_by uuid not null references auth.users(id) on delete restrict,
  collected_at timestamptz not null default now(),
  note text not null default ''
);
create index if not exists sports_booking_collections_facility_idx
  on public.sports_booking_collections(facility_id,collected_at desc);
create table if not exists public.sports_commission_settlements (
  id uuid primary key default gen_random_uuid(),
  facility_id uuid not null references public.sports_facilities(id) on delete restrict,
  amount numeric(10,2) not null check (amount > 0),
  idempotency_key uuid not null unique,
  received_by uuid not null references auth.users(id) on delete restrict,
  received_at timestamptz not null default now(),
  reference text not null default '',
  note text not null default ''
);
create index if not exists sports_commission_settlements_facility_idx
  on public.sports_commission_settlements(facility_id,received_at desc);

alter table public.sports_facility_commission_settings enable row level security;
alter table public.sports_booking_collections enable row level security;
alter table public.sports_commission_settlements enable row level security;
revoke all on public.sports_facility_commission_settings,public.sports_booking_collections,public.sports_commission_settlements from public,anon,authenticated;

create or replace function public.sports_owner_record_booking_collection(p_booking_id uuid,p_note text default '')
returns table(gross_amount numeric,commission_rate numeric,commission_due numeric,collected_at timestamptz)
language plpgsql security definer set search_path=''
as $$
declare
  v_owner uuid;
  v_facility uuid;
  v_status text;
  v_ends timestamptz;
  v_amount numeric(10,2);
  v_rate numeric(5,2);
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
  select f.owner_user_id,f.id,b.status,b.ends_at,b.amount
    into v_owner,v_facility,v_status,v_ends,v_amount
  from public.sports_bookings b
  join public.sports_courts c on c.id=b.court_id
  join public.sports_facilities f on f.id=c.facility_id
  where b.id=p_booking_id
  for update of b;
  if not found or v_owner is distinct from auth.uid() then
    raise exception 'Booking not found or not owned by you' using errcode='42501';
  end if;
  if v_status not in ('confirmed','completed') or (v_status='confirmed' and (select b.starts_at from public.sports_bookings b where b.id=p_booking_id)>now()) or (v_status='completed' and v_ends>now()) then
    raise exception 'Record cash collection only after the confirmed booking has reached its start time' using errcode='55000';
  end if;
  -- Serialize collection accruals with admin settlements for this facility.
  perform 1 from public.sports_facilities f where f.id=v_facility for update;
  select coalesce(s.commission_rate,0) into v_rate
    from (select 1) seed
    left join public.sports_facility_commission_settings s on s.facility_id=v_facility;
  insert into public.sports_booking_collections(
    booking_id,facility_id,gross_amount,commission_rate,commission_due,collected_by,note
  ) values (
    p_booking_id,v_facility,v_amount,v_rate,round(v_amount*v_rate/100,2),auth.uid(),left(trim(coalesce(p_note,'')),500)
  );
  return query select c.gross_amount,c.commission_rate,c.commission_due,c.collected_at
    from public.sports_booking_collections c where c.booking_id=p_booking_id;
exception when unique_violation then
  raise exception 'Cash collection has already been recorded for this booking' using errcode='23505';
end;
$$;

create or replace function public.sports_admin_set_facility_commission_rate(p_facility_id uuid,p_rate numeric)
returns void language plpgsql security definer set search_path=''
as $$
begin
  if auth.uid() is null or not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
    raise exception 'Platform administrator access required' using errcode='42501';
  end if;
  if p_rate is null or p_rate<0 or p_rate>100 then raise exception 'Commission rate must be between 0 and 100'; end if;
  if not exists(select 1 from public.sports_facilities f where f.id=p_facility_id) then raise exception 'Facility not found'; end if;
  insert into public.sports_facility_commission_settings(facility_id,commission_rate,updated_by,updated_at)
  values(p_facility_id,p_rate,auth.uid(),now())
  on conflict(facility_id) do update set commission_rate=excluded.commission_rate,updated_by=excluded.updated_by,updated_at=now();
end;
$$;

create or replace function public.sports_admin_record_commission_settlement(
  p_facility_id uuid,p_amount numeric,p_idempotency_key uuid,p_reference text default '',p_note text default ''
)
returns uuid language plpgsql security definer set search_path=''
as $$
declare
  v_due numeric(12,2);
  v_paid numeric(12,2);
  v_id uuid;
begin
  if auth.uid() is null or not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
    raise exception 'Platform administrator access required' using errcode='42501';
  end if;
  if p_amount is null or p_amount<=0 or p_idempotency_key is null then raise exception 'Invalid settlement amount or idempotency key'; end if;
  perform 1 from public.sports_facilities f where f.id=p_facility_id for update;
  if not found then raise exception 'Facility not found'; end if;
  select coalesce(sum(c.commission_due),0) into v_due
    from public.sports_booking_collections c where c.facility_id=p_facility_id;
  select coalesce(sum(s.amount),0) into v_paid
    from public.sports_commission_settlements s where s.facility_id=p_facility_id;
  if p_amount>v_due-v_paid then raise exception 'Settlement exceeds outstanding Maaref commission'; end if;
  insert into public.sports_commission_settlements(facility_id,amount,idempotency_key,received_by,reference,note)
  values(p_facility_id,p_amount,p_idempotency_key,auth.uid(),left(trim(coalesce(p_reference,'')),160),left(trim(coalesce(p_note,'')),500))
  returning id into v_id;
  return v_id;
exception when unique_violation then
  raise exception 'This settlement request was already recorded' using errcode='23505';
end;
$$;

create or replace function public.sports_admin_list_commission_accounts()
returns table(
 facility_id uuid,facility_name text,city text,owner_user_id uuid,commission_rate numeric,
 collected_bookings bigint,gross_collected numeric,commission_due numeric,commission_received numeric,outstanding numeric
)
language plpgsql stable security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 return query
 select f.id,f.name,f.city,f.owner_user_id,coalesce(cs.commission_rate,0),
  count(bc.booking_id),coalesce(sum(bc.gross_amount),0),coalesce(sum(bc.commission_due),0),
  coalesce((select sum(s.amount) from public.sports_commission_settlements s where s.facility_id=f.id),0),
  coalesce(sum(bc.commission_due),0)-coalesce((select sum(s.amount) from public.sports_commission_settlements s where s.facility_id=f.id),0)
 from public.sports_facilities f
 left join public.sports_facility_commission_settings cs on cs.facility_id=f.id
 left join public.sports_booking_collections bc on bc.facility_id=f.id
 group by f.id,f.name,f.city,f.owner_user_id,cs.commission_rate
 order by outstanding desc,f.name;
end;
$$;

drop function if exists public.sports_list_my_bookings();
create function public.sports_list_my_bookings()
returns table(
 id uuid,court_id uuid,facility_name text,court_name text,starts_at timestamptz,ends_at timestamptz,
 amount numeric,currency text,status text,customer_note text,owner_note text,is_customer boolean,
 cash_collected boolean,collected_at timestamptz
)
language sql stable security definer set search_path=''
as $$
 select b.id,b.court_id,f.name,c.name,b.starts_at,b.ends_at,b.amount,b.currency,b.status,b.customer_note,b.owner_note,
  (b.customer_user_id=auth.uid()),(bc.booking_id is not null),bc.collected_at
 from public.sports_bookings b
 join public.sports_courts c on c.id=b.court_id
 join public.sports_facilities f on f.id=c.facility_id
 left join public.sports_booking_collections bc on bc.booking_id=b.id
 where auth.uid() is not null and (b.customer_user_id=auth.uid() or f.owner_user_id=auth.uid())
 order by b.starts_at desc
$$;

drop function if exists public.sports_admin_list_bookings();
create function public.sports_admin_list_bookings()
returns table(
 id uuid,facility_name text,court_name text,city text,customer_user_id uuid,owner_user_id uuid,
 starts_at timestamptz,ends_at timestamptz,amount numeric,currency text,status text,created_at timestamptz,
 cash_collected boolean,collected_at timestamptz,commission_rate numeric,commission_due numeric
)
language plpgsql stable security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 return query
 select b.id,f.name,c.name,f.city,b.customer_user_id,f.owner_user_id,b.starts_at,b.ends_at,
  b.amount,b.currency,b.status,b.created_at,(bc.booking_id is not null),bc.collected_at,
  coalesce(bc.commission_rate,cs.commission_rate,0),coalesce(bc.commission_due,0)
 from public.sports_bookings b
 join public.sports_courts c on c.id=b.court_id
 join public.sports_facilities f on f.id=c.facility_id
 left join public.sports_booking_collections bc on bc.booking_id=b.id
 left join public.sports_facility_commission_settings cs on cs.facility_id=f.id
 order by b.created_at desc,b.id
 limit 200;
end;
$$;

revoke all on function public.sports_owner_record_booking_collection(uuid,text) from public,anon,authenticated;
revoke all on function public.sports_admin_set_facility_commission_rate(uuid,numeric) from public,anon,authenticated;
revoke all on function public.sports_admin_record_commission_settlement(uuid,numeric,uuid,text,text) from public,anon,authenticated;
revoke all on function public.sports_admin_list_commission_accounts() from public,anon,authenticated;
revoke all on function public.sports_list_my_bookings() from public,anon,authenticated;
revoke all on function public.sports_admin_list_bookings() from public,anon,authenticated;
grant execute on function public.sports_owner_record_booking_collection(uuid,text) to authenticated;
grant execute on function public.sports_admin_set_facility_commission_rate(uuid,numeric) to authenticated;
grant execute on function public.sports_admin_record_commission_settlement(uuid,numeric,uuid,text,text) to authenticated;
grant execute on function public.sports_admin_list_commission_accounts() to authenticated;
grant execute on function public.sports_list_my_bookings() to authenticated;
grant execute on function public.sports_admin_list_bookings() to authenticated;
