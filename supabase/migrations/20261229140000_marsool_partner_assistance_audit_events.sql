-- Append-only support audit stream for Marsool partner-courier assistance.
-- No client policies or grants: lifecycle writes will be added only through
-- narrowly-scoped trusted RPCs after the authorization layer is reviewed.

create table public.marsool_partner_assistance_events (
  id uuid primary key default gen_random_uuid(),
  assistance_id uuid not null references public.marsool_partner_assistance(id) on delete restrict,
  request_id uuid not null references public.marsool_delivery_requests(id) on delete restrict,
  actor_user_id uuid references auth.users(id) on delete restrict,
  event_type text not null check (event_type in (
    'primary_requested',
    'support_selected_partner',
    'offer_sent',
    'partner_accepted',
    'partner_declined',
    'offer_expired',
    'addresses_revealed',
    'assistance_started',
    'compensation_agreed',
    'assistance_ended',
    'assistance_cancelled',
    'settlement_approved'
  )),
  previous_status text,
  resulting_status text,
  reason text,
  event_details jsonb not null default '{}'::jsonb,
  idempotency_key text not null unique,
  created_at timestamptz not null default now()
);

create index marsool_partner_assistance_events_timeline_idx
  on public.marsool_partner_assistance_events (assistance_id, created_at, id);

create index marsool_partner_assistance_events_request_idx
  on public.marsool_partner_assistance_events (request_id, created_at);

alter table public.marsool_partner_assistance_events enable row level security;
revoke all on public.marsool_partner_assistance_events from anon, authenticated;

comment on table public.marsool_partner_assistance_events is
  'Append-only audit timeline for support-controlled assisting-courier workflow; not a second delivery request or assignment.';
