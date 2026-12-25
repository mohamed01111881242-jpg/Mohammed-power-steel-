-- Negotiation foundation for customer/provider conversations.
-- No existing business records are modified; sessions are created for new and existing offers.
create table if not exists public.negotiation_sessions (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.service_requests(id) on delete cascade,
  offer_id uuid not null unique references public.offers(id) on delete cascade,
  customer_organization_id uuid not null references public.organizations(id) on delete cascade,
  provider_organization_id uuid not null references public.organizations(id) on delete cascade,
  status text not null default 'active'
    check (status in ('active','awaiting_customer_approval','awaiting_provider_approval','agreed','cancelled')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.negotiation_messages (
  id uuid primary key default gen_random_uuid(),
  session_id uuid not null references public.negotiation_sessions(id) on delete cascade,
  sender_type text not null check (sender_type in ('customer','provider','ai','system')),
  sender_user_id uuid references auth.users(id) on delete set null,
  body text not null check (length(body) between 1 and 4000),
  is_shared boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists public.deal_agreements (
  id uuid primary key default gen_random_uuid(),
  session_id uuid not null unique references public.negotiation_sessions(id) on delete cascade,
  final_terms jsonb not null,
  status text not null default 'proposed'
    check (status in ('proposed','partially_approved','agreed','rejected')),
  customer_approved_at timestamptz,
  provider_approved_at timestamptz,
  agreed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists negotiation_sessions_customer_idx
  on public.negotiation_sessions(customer_organization_id, updated_at desc);
create index if not exists negotiation_sessions_provider_idx
  on public.negotiation_sessions(provider_organization_id, updated_at desc);
create index if not exists negotiation_messages_session_idx
  on public.negotiation_messages(session_id, created_at);

alter table public.negotiation_sessions enable row level security;
alter table public.negotiation_messages enable row level security;
alter table public.deal_agreements enable row level security;

revoke all on public.negotiation_sessions, public.negotiation_messages, public.deal_agreements from public, anon;
grant select on public.negotiation_sessions, public.negotiation_messages, public.deal_agreements to authenticated;

drop policy if exists "negotiation_sessions_participants_read" on public.negotiation_sessions;
create policy "negotiation_sessions_participants_read"
on public.negotiation_sessions for select to authenticated
using (
  private.is_org_member(customer_organization_id)
  or private.is_org_member(provider_organization_id)
);

drop policy if exists "negotiation_messages_visible_to_participants" on public.negotiation_messages;
create policy "negotiation_messages_visible_to_participants"
on public.negotiation_messages for select to authenticated
using (
  exists (
    select 1
    from public.negotiation_sessions s
    where s.id = negotiation_messages.session_id
      and (
        private.is_org_member(s.customer_organization_id)
        or private.is_org_member(s.provider_organization_id)
      )
      and (
        negotiation_messages.is_shared = true
        or negotiation_messages.sender_user_id = (select auth.uid())
      )
  )
);

drop policy if exists "deal_agreements_participants_read" on public.deal_agreements;
create policy "deal_agreements_participants_read"
on public.deal_agreements for select to authenticated
using (
  exists (
    select 1 from public.negotiation_sessions s
    where s.id = deal_agreements.session_id
      and (
        private.is_org_member(s.customer_organization_id)
        or private.is_org_member(s.provider_organization_id)
      )
  )
);

create or replace function public.create_negotiation_session_for_offer()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_customer_org uuid;
begin
  select r.organization_id into v_customer_org
  from public.service_requests r
  where r.id = new.request_id;

  if v_customer_org is null then
    raise exception 'Customer organization for offer request was not found';
  end if;

  insert into public.negotiation_sessions (
    request_id, offer_id, customer_organization_id, provider_organization_id
  ) values (
    new.request_id, new.id, v_customer_org, new.provider_organization_id
  )
  on conflict (offer_id) do nothing;

  return new;
end;
$$;

revoke all on function public.create_negotiation_session_for_offer() from public, anon, authenticated;
drop trigger if exists offers_create_negotiation_session on public.offers;
create trigger offers_create_negotiation_session
after insert on public.offers
for each row execute function public.create_negotiation_session_for_offer();

-- Backfill one conversation for each offer already in the marketplace.
insert into public.negotiation_sessions (
  request_id, offer_id, customer_organization_id, provider_organization_id
)
select o.request_id, o.id, r.organization_id, o.provider_organization_id
from public.offers o
join public.service_requests r on r.id = o.request_id
on conflict (offer_id) do nothing;
