-- Maaref collective purchasing / contracting foundation.
-- This migration only creates isolated deal, participant-consent, and provider-offer tables.
-- It does not collect payments, guarantee a discount, or automatically bind any party.
-- Apply only after review and staging validation.

create table if not exists public.collective_deals (
  id uuid primary key default gen_random_uuid(),
  organizer_organization_id uuid not null references public.organizations(id) on delete restrict,
  created_by uuid not null references auth.users(id) on delete restrict,
  title text not null check (char_length(btrim(title)) between 4 and 160),
  description text not null default '' check (char_length(description) <= 4000),
  category text not null check (category in ('materials','product','contracting','manufacturing','execution','other')),
  city text not null check (char_length(btrim(city)) between 2 and 100),
  target_quantity numeric(14,3) not null check (target_quantity > 0),
  unit text not null check (char_length(btrim(unit)) between 1 and 40),
  target_budget_per_unit numeric(14,2) check (target_budget_per_unit is null or target_budget_per_unit >= 0),
  min_participants integer not null default 3 check (min_participants between 2 and 500),
  closes_at timestamptz not null,
  status text not null default 'open' check (status in ('open','closed','cancelled')),
  created_at timestamptz not null default now(),
  constraint collective_deals_closes_in_future check (closes_at > created_at)
);

create table if not exists public.collective_deal_participants (
  id uuid primary key default gen_random_uuid(),
  deal_id uuid not null references public.collective_deals(id) on delete restrict,
  organization_id uuid not null references public.organizations(id) on delete restrict,
  user_id uuid not null references auth.users(id) on delete restrict,
  requested_quantity numeric(14,3) not null check (requested_quantity > 0),
  note text not null default '' check (char_length(note) <= 1000),
  status text not null default 'joined' check (status in ('joined','withdrawn')),
  consented_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);

-- One active commitment per customer organization; a withdrawn organization may rejoin
-- with a new, separately timestamped consent record.
create unique index if not exists collective_deal_one_active_participation
  on public.collective_deal_participants(deal_id, organization_id)
  where status = 'joined';
create index if not exists collective_deal_participants_deal_status_idx
  on public.collective_deal_participants(deal_id, status);

create table if not exists public.collective_deal_offers (
  id uuid primary key default gen_random_uuid(),
  deal_id uuid not null references public.collective_deals(id) on delete restrict,
  provider_organization_id uuid not null references public.organizations(id) on delete restrict,
  submitted_by uuid not null references auth.users(id) on delete restrict,
  unit_price numeric(14,2) not null check (unit_price >= 0),
  estimated_days integer check (estimated_days is null or estimated_days between 1 and 3650),
  terms text not null default '' check (char_length(terms) <= 3000),
  status text not null default 'submitted' check (status in ('submitted','withdrawn','selected','rejected')),
  created_at timestamptz not null default now(),
  constraint collective_deal_offer_once_per_provider unique (deal_id, provider_organization_id)
);

create unique index if not exists collective_deal_single_selected_offer
  on public.collective_deal_offers(deal_id)
  where status = 'selected';
create index if not exists collective_deal_offers_deal_status_idx
  on public.collective_deal_offers(deal_id, status);

alter table public.collective_deals enable row level security;
alter table public.collective_deal_participants enable row level security;
alter table public.collective_deal_offers enable row level security;

-- Keep the tables unavailable to anonymous users except for the public deal catalogue.
revoke all on public.collective_deals from anon, authenticated;
revoke all on public.collective_deal_participants from anon, authenticated;
revoke all on public.collective_deal_offers from anon, authenticated;
-- Authenticated users need full deal rows for organizer workflows. Anonymous
-- discovery is restricted to non-sensitive catalogue columns so auth user UUIDs
-- and internal organizer identifiers are not exposed publicly.
grant select on public.collective_deals to authenticated;
grant select (
  id, title, description, category, city, target_quantity, unit,
  target_budget_per_unit, min_participants, closes_at, status, created_at
) on public.collective_deals to anon;
grant insert (organizer_organization_id, created_by, title, description, category, city, target_quantity, unit, target_budget_per_unit, min_participants, closes_at)
  on public.collective_deals to authenticated;
grant update (title, description, category, city, target_quantity, unit, target_budget_per_unit, min_participants, closes_at, status)
  on public.collective_deals to authenticated;
grant select on public.collective_deal_participants to authenticated;
grant insert (deal_id, organization_id, user_id, requested_quantity, note)
  on public.collective_deal_participants to authenticated;
grant update (status) on public.collective_deal_participants to authenticated;
grant select on public.collective_deal_offers to authenticated;
grant insert (deal_id, provider_organization_id, submitted_by, unit_price, estimated_days, terms)
  on public.collective_deal_offers to authenticated;
grant update (status) on public.collective_deal_offers to authenticated;
grant all on public.collective_deals, public.collective_deal_participants, public.collective_deal_offers to service_role;

-- Public can discover open, non-expired deals; authenticated organizers can also read
-- their own closed/cancelled deals.
drop policy if exists collective_deals_public_read on public.collective_deals;
create policy collective_deals_public_read
  on public.collective_deals for select to anon, authenticated
  using (status = 'open' and closes_at > now());

drop policy if exists collective_deals_organizer_read on public.collective_deals;
create policy collective_deals_organizer_read
  on public.collective_deals for select to authenticated
  using (private.is_org_member(organizer_organization_id) or private.is_platform_admin());

drop policy if exists collective_deals_customer_create on public.collective_deals;
create policy collective_deals_customer_create
  on public.collective_deals for insert to authenticated
  with check (
    created_by = (select auth.uid())
    and status = 'open'
    and closes_at > now()
    and private.has_org_role(organizer_organization_id, array['owner','admin','manager'])
    and exists (
      select 1 from public.organizations o
      where o.id = organizer_organization_id and o.account_type = 'customer'
    )
  );

drop policy if exists collective_deals_organizer_update on public.collective_deals;
create policy collective_deals_organizer_update
  on public.collective_deals for update to authenticated
  using (
    status = 'open'
    and private.has_org_role(organizer_organization_id, array['owner','admin','manager'])
  )
  with check (
    private.has_org_role(organizer_organization_id, array['owner','admin','manager'])
    and status in ('open','closed','cancelled')
  );

-- Participant rows expose identities and quantities only to the participant and organizer.
drop policy if exists collective_deal_participants_party_read on public.collective_deal_participants;
create policy collective_deal_participants_party_read
  on public.collective_deal_participants for select to authenticated
  using (
    private.is_org_member(organization_id)
    or exists (
      select 1 from public.collective_deals d
      where d.id = deal_id
        and private.is_org_member(d.organizer_organization_id)
    )
    or private.is_platform_admin()
  );

drop policy if exists collective_deal_participants_customer_join on public.collective_deal_participants;
create policy collective_deal_participants_customer_join
  on public.collective_deal_participants for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and status = 'joined'
    and consented_at <= now()
    and private.is_org_member(organization_id)
    and exists (
      select 1 from public.organizations o
      where o.id = organization_id and o.account_type = 'customer'
    )
    and exists (
      select 1 from public.collective_deals d
      where d.id = deal_id
        and d.status = 'open'
        and d.closes_at > now()
        and d.organizer_organization_id <> organization_id
    )
  );

drop policy if exists collective_deal_participants_self_withdraw on public.collective_deal_participants;
create policy collective_deal_participants_self_withdraw
  on public.collective_deal_participants for update to authenticated
  using (
    user_id = (select auth.uid())
    and status = 'joined'
  )
  with check (
    user_id = (select auth.uid())
    and status = 'withdrawn'
  );

-- Suppliers, factories, workshops, contractors and service companies can compete.
-- Only the deal organizer sees all submitted offers; participants see the selected offer.
drop policy if exists collective_deal_offers_party_read on public.collective_deal_offers;
create policy collective_deal_offers_party_read
  on public.collective_deal_offers for select to authenticated
  using (
    private.is_org_member(provider_organization_id)
    or exists (
      select 1 from public.collective_deals d
      where d.id = deal_id
        and private.is_org_member(d.organizer_organization_id)
    )
    or (
      status = 'selected'
      and exists (
        select 1 from public.collective_deal_participants p
        where p.deal_id = collective_deal_offers.deal_id
          and p.status = 'joined'
          and private.is_org_member(p.organization_id)
      )
    )
    or private.is_platform_admin()
  );

drop policy if exists collective_deal_offers_provider_submit on public.collective_deal_offers;
create policy collective_deal_offers_provider_submit
  on public.collective_deal_offers for insert to authenticated
  with check (
    submitted_by = (select auth.uid())
    and status = 'submitted'
    and private.has_org_role(provider_organization_id, array['owner','admin','manager'])
    and exists (
      select 1 from public.organizations o
      where o.id = provider_organization_id
        and o.account_type in ('company','contractor','workshop','factory','professional','supplier')
    )
    and exists (
      select 1 from public.collective_deals d
      where d.id = deal_id
        and d.status = 'open'
        and d.closes_at > now()
        and d.organizer_organization_id <> provider_organization_id
    )
  );

-- A provider may only withdraw its own submitted offer. It cannot select itself.
drop policy if exists collective_deal_offers_provider_withdraw on public.collective_deal_offers;
create policy collective_deal_offers_provider_withdraw
  on public.collective_deal_offers for update to authenticated
  using (
    status = 'submitted'
    and private.has_org_role(provider_organization_id, array['owner','admin','manager'])
  )
  with check (
    status = 'withdrawn'
    and private.has_org_role(provider_organization_id, array['owner','admin','manager'])
  );

-- Only the organizer can select/reject a provider's submitted offer.
drop policy if exists collective_deal_offers_organizer_decide on public.collective_deal_offers;
create policy collective_deal_offers_organizer_decide
  on public.collective_deal_offers for update to authenticated
  using (
    status = 'submitted'
    and exists (
      select 1 from public.collective_deals d
      where d.id = deal_id
        and private.has_org_role(d.organizer_organization_id, array['owner','admin','manager'])
    )
  )
  with check (
    status in ('selected','rejected')
    and exists (
      select 1 from public.collective_deals d
      where d.id = deal_id
        and d.status = 'open'
        and d.closes_at > now()
        and private.has_org_role(d.organizer_organization_id, array['owner','admin','manager'])
    )
  );


-- Once a customer has joined, deal terms are frozen. The organizer can still close
-- or cancel the deal, but cannot change the agreed scope, quantity, budget, or deadline.
create or replace function private.guard_collective_deal_terms_after_join()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  if (
    new.title, new.description, new.category, new.city, new.target_quantity,
    new.unit, new.target_budget_per_unit, new.min_participants, new.closes_at
  ) is distinct from (
    old.title, old.description, old.category, old.city, old.target_quantity,
    old.unit, old.target_budget_per_unit, old.min_participants, old.closes_at
  ) and exists (
    select 1 from public.collective_deal_participants p
    where p.deal_id = old.id and p.status = 'joined'
  ) then
    raise exception 'Deal terms cannot change after a customer organization joins'
      using errcode = '23514';
  end if;
  return new;
end;
$function$;

revoke all on function private.guard_collective_deal_terms_after_join() from public, anon, authenticated;

drop trigger if exists guard_collective_deal_terms_after_join on public.collective_deals;
create trigger guard_collective_deal_terms_after_join
  before update on public.collective_deals
  for each row execute function private.guard_collective_deal_terms_after_join();

comment on table public.collective_deals is
  'Maaref collective purchase/contract opportunities. No online payment or automatic contract is implied.';
comment on table public.collective_deal_participants is
  'Explicit customer-organization consent and requested quantity for a collective deal.';
comment on table public.collective_deal_offers is
  'Provider quotes for collective deals; only the organizer sees all offers and participants see the selected offer.';


-- Serialize joins, supplier submissions, and award decisions against deal closure.
-- This is an invoker trigger: it does not bypass RLS or elevate privileges.
-- Locking the parent deal row prevents a join/offer from racing with a close/cancel
-- or terms update. The parent row is re-read after the lock is acquired.
create or replace function private.lock_collective_deal_for_child_write()
returns trigger
language plpgsql
set search_path = ''
as $function$
declare
  v_deal_id uuid;
  v_status text;
  v_closes_at timestamptz;
begin
  v_deal_id := new.deal_id;

  select d.status, d.closes_at
    into v_status, v_closes_at
  from public.collective_deals d
  where d.id = v_deal_id
  for update;

  if not found then
    raise exception 'Collective deal is unavailable'
      using errcode = '23503';
  end if;

  if v_status <> 'open' or v_closes_at <= clock_timestamp() then
    raise exception 'Collective deal is not open for this action'
      using errcode = '23514';
  end if;

  return new;
end;
$function$;

revoke all on function private.lock_collective_deal_for_child_write() from public, anon, authenticated;

drop trigger if exists lock_collective_deal_before_participation on public.collective_deal_participants;
create trigger lock_collective_deal_before_participation
  before insert on public.collective_deal_participants
  for each row execute function private.lock_collective_deal_for_child_write();

drop trigger if exists lock_collective_deal_before_offer on public.collective_deal_offers;
create trigger lock_collective_deal_before_offer
  before insert on public.collective_deal_offers
  for each row execute function private.lock_collective_deal_for_child_write();

drop trigger if exists lock_collective_deal_before_award on public.collective_deal_offers;
create trigger lock_collective_deal_before_award
  before update of status on public.collective_deal_offers
  for each row
  when (new.status in ('selected','rejected'))
  execute function private.lock_collective_deal_for_child_write();
