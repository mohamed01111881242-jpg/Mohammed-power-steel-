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
  status text not null default 'pending' check (status in ('pending','processing','delivered','failed')),
  attempt_count integer not null default 0 check (attempt_count>=0),
  available_at timestamptz not null default now(),
  locked_until timestamptz,
  delivered_at timestamptz,
  last_error_code text,
  created_at timestamptz not null default now(),
  unique(event_id,recipient_scope)
);

create index if not exists booking_notification_outbox_claim_idx
  on public.booking_notification_outbox(status,available_at,created_at)
  where status in ('pending','failed');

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
grant select,insert,update on public.booking_notification_outbox to service_role;
revoke all on function public.booking_enqueue_notification_event() from public,anon,authenticated;

comment on table public.booking_notification_outbox is
  'Transactional booking event outbox. Delivery is performed by a service worker; clients cannot read or mutate it.';

create or replace function public.booking_claim_notification_outbox(p_limit integer default 25)
returns setof public.booking_notification_outbox
language plpgsql
security definer
set search_path=''
as $function$
begin
  if coalesce(auth.role(),'') <> 'service_role' then
    raise exception 'Service worker access required' using errcode='42501';
  end if;

  return query
  with candidates as (
    select o.id
    from public.booking_notification_outbox o
    where (
      o.status in ('pending','failed') and o.available_at<=now()
    ) or (
      o.status='processing' and o.locked_until is not null and o.locked_until<=now()
    )
    order by o.available_at,o.created_at
    for update skip locked
    limit least(greatest(coalesce(p_limit,25),1),100)
  )
  update public.booking_notification_outbox o
  set status='processing',
      attempt_count=o.attempt_count+1,
      locked_until=now()+interval '2 minutes'
  from candidates c
  where o.id=c.id
  returning o.*;
end;
$function$;

revoke all on function public.booking_claim_notification_outbox(integer) from public,anon,authenticated;
grant execute on function public.booking_claim_notification_outbox(integer) to service_role;
