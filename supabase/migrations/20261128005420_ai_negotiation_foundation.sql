
create table if not exists public.negotiation_sessions (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.service_requests(id) on delete cascade,
  offer_id uuid not null unique references public.offers(id) on delete cascade,
  customer_organization_id uuid not null references public.organizations(id),
  provider_organization_id uuid not null references public.organizations(id),
  status text not null default 'negotiating'
    check (status in ('negotiating','awaiting_customer_approval','awaiting_provider_approval','agreed','cancelled','human_review')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists negotiation_sessions_customer_idx
  on public.negotiation_sessions(customer_organization_id, updated_at desc);
create index if not exists negotiation_sessions_provider_idx
  on public.negotiation_sessions(provider_organization_id, updated_at desc);

create table if not exists public.negotiation_messages (
  id uuid primary key default gen_random_uuid(),
  session_id uuid not null references public.negotiation_sessions(id) on delete cascade,
  sender_type text not null check (sender_type in ('customer','provider','ai','system')),
  sender_user_id uuid references auth.users(id),
  audience text not null default 'both' check (audience in ('both','customer_only','provider_only','internal')),
  body text not null,
  extracted_terms jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists negotiation_messages_session_idx
  on public.negotiation_messages(session_id, created_at);

create table if not exists public.negotiation_private_terms (
  id uuid primary key default gen_random_uuid(),
  session_id uuid not null references public.negotiation_sessions(id) on delete cascade,
  organization_id uuid not null references public.organizations(id) on delete cascade,
  created_by uuid not null references auth.users(id),
  private_terms jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now(),
  unique(session_id, organization_id)
);

create table if not exists public.deal_agreements (
  id uuid primary key default gen_random_uuid(),
  session_id uuid not null unique references public.negotiation_sessions(id) on delete cascade,
  final_terms jsonb not null,
  status text not null default 'proposed' check (status in ('proposed','partially_approved','agreed','rejected')),
  customer_approved_at timestamptz,
  provider_approved_at timestamptz,
  agreed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.negotiation_sessions enable row level security;
alter table public.negotiation_messages enable row level security;
alter table public.negotiation_private_terms enable row level security;
alter table public.deal_agreements enable row level security;

drop policy if exists negotiation_sessions_participant_read on public.negotiation_sessions;
create policy negotiation_sessions_participant_read on public.negotiation_sessions
for select to authenticated
using (private.is_org_member(customer_organization_id) or private.is_org_member(provider_organization_id) or private.is_platform_admin());

drop policy if exists negotiation_messages_participant_read on public.negotiation_messages;
create policy negotiation_messages_participant_read on public.negotiation_messages
for select to authenticated
using (
  private.is_platform_admin()
  or exists (
    select 1 from public.negotiation_sessions s
    where s.id = negotiation_messages.session_id
      and (
        (audience in ('both','customer_only') and private.is_org_member(s.customer_organization_id))
        or (audience in ('both','provider_only') and private.is_org_member(s.provider_organization_id))
      )
  )
);

drop policy if exists negotiation_messages_participant_insert on public.negotiation_messages;
create policy negotiation_messages_participant_insert on public.negotiation_messages
for insert to authenticated
with check (
  sender_user_id = (select auth.uid())
  and (
    (sender_type = 'customer' and exists (
      select 1 from public.negotiation_sessions s
      where s.id = negotiation_messages.session_id and private.is_org_member(s.customer_organization_id)
    ))
    or
    (sender_type = 'provider' and exists (
      select 1 from public.negotiation_sessions s
      where s.id = negotiation_messages.session_id and private.is_org_member(s.provider_organization_id)
    ))
  )
  and audience <> 'internal'
);

drop policy if exists negotiation_private_terms_own_org on public.negotiation_private_terms;
create policy negotiation_private_terms_own_org on public.negotiation_private_terms
for all to authenticated
using (private.is_org_member(organization_id))
with check (private.is_org_member(organization_id) and created_by = (select auth.uid()));

drop policy if exists deal_agreements_participant_read on public.deal_agreements;
create policy deal_agreements_participant_read on public.deal_agreements
for select to authenticated
using (
  private.is_platform_admin()
  or exists (
    select 1 from public.negotiation_sessions s
    where s.id = deal_agreements.session_id
      and (private.is_org_member(s.customer_organization_id) or private.is_org_member(s.provider_organization_id))
  )
);

create or replace function public.approve_negotiated_agreement(p_agreement_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.negotiation_sessions%rowtype;
  v_agreement public.deal_agreements%rowtype;
  v_is_customer boolean;
  v_is_provider boolean;
begin
  if (select auth.uid()) is null then raise exception 'Sign in is required'; end if;
  select * into v_agreement from public.deal_agreements where id = p_agreement_id for update;
  if not found then raise exception 'Agreement not found'; end if;
  select * into v_session from public.negotiation_sessions where id = v_agreement.session_id;
  v_is_customer := private.is_org_member(v_session.customer_organization_id);
  v_is_provider := private.is_org_member(v_session.provider_organization_id);
  if not v_is_customer and not v_is_provider then raise exception 'Only deal participants can approve'; end if;
  if v_agreement.status = 'rejected' then raise exception 'Agreement was rejected'; end if;
  if v_is_customer and v_agreement.customer_approved_at is null then
    update public.deal_agreements set customer_approved_at = now(), updated_at = now() where id = p_agreement_id;
  elsif v_is_provider and v_agreement.provider_approved_at is null then
    update public.deal_agreements set provider_approved_at = now(), updated_at = now() where id = p_agreement_id;
  end if;
  select * into v_agreement from public.deal_agreements where id = p_agreement_id;
  if v_agreement.customer_approved_at is not null and v_agreement.provider_approved_at is not null then
    update public.deal_agreements set status = 'agreed', agreed_at = coalesce(agreed_at, now()), updated_at = now() where id = p_agreement_id;
    update public.negotiation_sessions set status = 'agreed', updated_at = now() where id = v_session.id;
    return 'agreed';
  end if;
  update public.deal_agreements set status = 'partially_approved', updated_at = now() where id = p_agreement_id and status = 'proposed';
  update public.negotiation_sessions set status = case when v_is_customer then 'awaiting_provider_approval' else 'awaiting_customer_approval' end, updated_at = now() where id = v_session.id;
  return 'awaiting_other_party';
end;
$$;

create or replace function private.create_negotiation_session_for_offer()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_customer_org uuid;
begin
  select r.organization_id into v_customer_org
  from public.service_requests r where r.id = new.request_id;
  if v_customer_org is not null then
    insert into public.negotiation_sessions(request_id, offer_id, customer_organization_id, provider_organization_id)
    values (new.request_id, new.id, v_customer_org, new.provider_organization_id)
    on conflict (offer_id) do nothing;
  end if;
  return new;
end;
$$;
drop trigger if exists create_negotiation_session_after_offer on public.offers;
create trigger create_negotiation_session_after_offer
after insert on public.offers
for each row execute function private.create_negotiation_session_for_offer();

grant select, insert on public.negotiation_messages to authenticated;
grant select on public.negotiation_sessions, public.deal_agreements to authenticated;
grant select, insert, update on public.negotiation_private_terms to authenticated;
grant execute on function public.approve_negotiated_agreement(uuid) to authenticated;
