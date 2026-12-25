-- PROPOSAL ONLY — DO NOT APPLY TO PRODUCTION.
-- Transactional notification outbox for booking lifecycle events.
-- The outbox stores identifiers and template keys only; no phone, email, or customer PII.
-- A service worker performs actual delivery and marks rows delivered/retryable.

create table if not exists public.booking_notification_outbox (
  id uuid primary key default gen_random_uuid(),
  event_id bigint not null references public.booking_reservation_events(id) on delete restrict,
  reservation_id uuid not null references public.booking_reservations(id) on delete restrict,
  organization_id uuid not null references public.booking_providers(organization_id) on delete restrict,
  recipient_scope text not null check (recipient_scope in ('customer','organization')),
  recipient_user_id uuid references auth.users(id) on delete set null,
  template_key text not null check (template_key in (
    'booking_created','booking_confirmed','booking_rejected','booking_cancelled','booking_expired'
  )),
  delivery_channel text not null default 'in_app' check (delivery_channel in ('in_app')),
  status text not null default 'pending' check (status in ('pending','processing','delivered','dead')),
  attempt_count integer not null default 0 check (attempt_count between 0 and 8),
  lease_token uuid,
  available_at timestamptz not null default now(),
  locked_until timestamptz,
  delivered_at timestamptz,
  last_error_code text,
  created_at timestamptz not null default now(),
  unique(event_id,recipient_scope)
);

-- Make this proposal safe to re-run if an earlier draft was installed in an
-- isolated test database. Existing in-flight claims are returned to the queue;
-- stale pre-token workers cannot finish them.
alter table public.booking_notification_outbox
  add column if not exists lease_token uuid;
alter table public.booking_notification_outbox
  drop constraint if exists booking_notification_outbox_status_check;
update public.booking_notification_outbox
set status=case when attempt_count>=8 then 'dead' else 'pending' end,
    attempt_count=least(attempt_count,8),
    locked_until=null,
    lease_token=null
where status='failed'
   or (status='processing' and lease_token is null)
   or attempt_count>8;
alter table public.booking_notification_outbox
  add constraint booking_notification_outbox_status_check
  check (status in ('pending','processing','delivered','dead'));
alter table public.booking_notification_outbox
  drop constraint if exists booking_notification_outbox_attempt_count_check;
alter table public.booking_notification_outbox
  add constraint booking_notification_outbox_attempt_count_check
  check (attempt_count between 0 and 8);

create index if not exists booking_notification_outbox_claim_idx
  on public.booking_notification_outbox(status,available_at,created_at)
  where status in ('pending');

create or replace function public.booking_enqueue_notification_event()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_customer_id uuid;
  v_organization_id uuid;
  v_template text;
begin
  v_template := case new.event_type
    when 'created' then 'booking_created'
    when 'confirmed' then 'booking_confirmed'
    when 'rejected' then 'booking_rejected'
    when 'cancelled' then 'booking_cancelled'
    when 'expired' then 'booking_expired'
    else null
  end;

  if v_template is null then
    raise exception 'Unsupported booking event type';
  end if;

  select b.customer_id,p.organization_id
  into v_customer_id,v_organization_id
  from public.booking_reservations b
  join public.booking_resources r on r.id=b.resource_id
  join public.booking_providers p on p.id=r.provider_id
  where b.id=new.reservation_id;

  if not found then raise exception 'Booking reservation not found for event'; end if;

  insert into public.booking_notification_outbox(
    event_id,reservation_id,organization_id,recipient_scope,recipient_user_id,template_key
  ) values
    (new.id,new.reservation_id,v_organization_id,'customer',v_customer_id,v_template),
    (new.id,new.reservation_id,v_organization_id,'organization',null,v_template)
  on conflict(event_id,recipient_scope) do nothing;

  return new;
end;
$function$;

drop trigger if exists booking_reservation_event_enqueue_notification
  on public.booking_reservation_events;
create trigger booking_reservation_event_enqueue_notification
after insert on public.booking_reservation_events
for each row execute function public.booking_enqueue_notification_event();

alter table public.booking_notification_outbox enable row level security;
revoke all on public.booking_notification_outbox from public,anon,authenticated;
revoke all on function public.booking_enqueue_notification_event() from public,anon,authenticated;

comment on table public.booking_notification_outbox is
  'Transactional booking event outbox. Delivery is performed by a service worker; clients cannot read or mutate it.';

-- A bounded sweeper releases stale pending holds and writes the normal event
-- so the outbox trigger creates notifications in the same transaction.
create or replace function public.booking_expire_stale_holds(p_limit integer default 100)
returns integer
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_expired_count integer;
begin
  if coalesce(auth.jwt()->>'role','') <> 'service_role' then
    raise exception 'Service worker access required' using errcode='42501';
  end if;

  with candidates as (
    select b.id
    from public.booking_reservations b
    where b.status='pending' and b.hold_expires_at is not null
      and b.hold_expires_at<=now()
    order by b.hold_expires_at,b.id
    for update skip locked
    limit least(greatest(coalesce(p_limit,100),1),500)
  ), expired as (
    update public.booking_reservations b
    set status='expired',hold_expires_at=null,updated_at=now()
    from candidates c
    where b.id=c.id and b.status='pending'
    returning b.id
  ), event_rows as (
    insert into public.booking_reservation_events(reservation_id,actor_user_id,event_type,reason)
    select e.id,null,'expired','pending_hold_timeout'
    from expired e
    returning id
  )
  select count(*)::integer into v_expired_count from event_rows;

  return coalesce(v_expired_count,0);
end;
$function$;

revoke all on function public.booking_expire_stale_holds(integer) from public,anon,authenticated;
grant execute on function public.booking_expire_stale_holds(integer) to service_role;

create or replace function public.booking_claim_notification_outbox(p_limit integer default 25)
returns setof public.booking_notification_outbox
language plpgsql
security definer
set search_path=''
as $function$
begin
  if coalesce(auth.jwt()->>'role','') <> 'service_role' then
    raise exception 'Service worker access required' using errcode='42501';
  end if;

  update public.booking_notification_outbox
  set status='dead',locked_until=null,lease_token=null,
      last_error_code=coalesce(last_error_code,'retry_limit_reached')
  where status='processing' and locked_until<=now() and attempt_count>=8;

  return query
  with candidates as (
    select o.id
    from public.booking_notification_outbox o
    where (
      o.status='pending' and o.available_at<=now() and o.attempt_count<8
    ) or (
      o.status='processing' and o.locked_until is not null
      and o.locked_until<=now() and o.attempt_count<8
    )
    order by o.available_at,o.created_at
    for update skip locked
    limit least(greatest(coalesce(p_limit,25),1),100)
  )
  update public.booking_notification_outbox o
  set status='processing',
      attempt_count=o.attempt_count+1,
      lease_token=gen_random_uuid(),
      locked_until=now()+interval '2 minutes'
  from candidates c
  where o.id=c.id
  returning o.*;
end;
$function$;

revoke all on function public.booking_claim_notification_outbox(integer) from public,anon,authenticated;
grant execute on function public.booking_claim_notification_outbox(integer) to service_role;

create or replace function public.booking_finish_notification_outbox(
  p_outbox_id uuid,
  p_lease_token uuid,
  p_delivered boolean,
  p_error_code text default null
) returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_row public.booking_notification_outbox;
  v_safe_error text;
begin
  if coalesce(auth.jwt()->>'role','') <> 'service_role' then
    raise exception 'Service worker access required' using errcode='42501';
  end if;
  if p_outbox_id is null or p_lease_token is null or p_delivered is null then
    raise exception 'Outbox id, lease token, and result are required';
  end if;

  select * into v_row
  from public.booking_notification_outbox
  where id=p_outbox_id and status='processing'
    and lease_token=p_lease_token and locked_until>now()
  for update;

  if not found then
    raise exception 'Outbox lease is stale or no longer owned' using errcode='40001';
  end if;

  if p_delivered then
    update public.booking_notification_outbox
    set status='delivered',delivered_at=now(),locked_until=null,
        lease_token=null,last_error_code=null
    where id=p_outbox_id;
    return jsonb_build_object('id',p_outbox_id,'status','delivered');
  end if;

  v_safe_error := case
    when p_error_code ~ '^[a-z0-9_]{1,64}$' then p_error_code
    else 'delivery_failed'
  end;

  if v_row.attempt_count>=8 then
    update public.booking_notification_outbox
    set status='dead',locked_until=null,lease_token=null,last_error_code=v_safe_error
    where id=p_outbox_id;
    return jsonb_build_object('id',p_outbox_id,'status','dead');
  end if;

  update public.booking_notification_outbox
  set status='pending',
      available_at=now()+make_interval(mins=>least(60,(2^least(v_row.attempt_count,6))::integer)),
      locked_until=null,lease_token=null,last_error_code=v_safe_error
  where id=p_outbox_id;

  return jsonb_build_object('id',p_outbox_id,'status','pending','retry_scheduled',true);
end;
$function$;

revoke all on function public.booking_finish_notification_outbox(uuid,uuid,boolean,text) from public,anon,authenticated;
grant execute on function public.booking_finish_notification_outbox(uuid,uuid,boolean,text) to service_role;
