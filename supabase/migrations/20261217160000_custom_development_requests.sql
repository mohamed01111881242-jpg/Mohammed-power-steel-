-- Customer-requested custom development intake, quotes, decisions, comments and audit.
-- This migration is intentionally committed to the feature branch only. Do not apply to production without review.

create table if not exists public.commercial_custom_development_requests (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  created_by uuid not null references auth.users(id) on delete restrict,
  title text not null check (char_length(btrim(title)) between 5 and 180),
  category text not null default 'other' check (category in ('workflow','integration','reporting','automation','mobile_app','standalone_system','other')),
  business_problem text not null check (char_length(btrim(business_problem)) between 20 and 6000),
  desired_outcome text not null check (char_length(btrim(desired_outcome)) between 10 and 4000),
  affected_roles text[] not null default '{}',
  priority text not null default 'normal' check (priority in ('low','normal','high','urgent')),
  status text not null default 'submitted' check (status in ('submitted','reviewing','needs_info','quoted','approved','in_development','testing','delivered','rejected','deferred','cancelled')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  reviewed_by uuid references auth.users(id) on delete set null,
  reviewed_at timestamptz
);

create index if not exists commercial_custom_development_requests_org_created_idx
  on public.commercial_custom_development_requests (organization_id, created_at desc);
create index if not exists commercial_custom_development_requests_status_created_idx
  on public.commercial_custom_development_requests (status, created_at desc);

create table if not exists public.commercial_custom_development_quotes (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.commercial_custom_development_requests(id) on delete restrict,
  version integer not null check (version > 0),
  scope text not null check (char_length(btrim(scope)) between 20 and 8000),
  deliverables text not null check (char_length(btrim(deliverables)) between 10 and 6000),
  exclusions text not null default '',
  price numeric(12,2) not null check (price >= 0),
  currency text not null default 'EGP' check (currency ~ '^[A-Z]{3}$'),
  estimated_days integer not null check (estimated_days between 1 and 3650),
  milestones jsonb not null default '[]'::jsonb check (jsonb_typeof(milestones) = 'array'),
  support_terms text not null default '',
  ip_model text not null default 'maaref_reusable' check (ip_model in ('maaref_reusable','customer_exclusive','standalone_license')),
  valid_until timestamptz,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  unique (request_id, version)
);

create index if not exists commercial_custom_development_quotes_request_idx
  on public.commercial_custom_development_quotes (request_id, version desc);

create table if not exists public.commercial_custom_development_quote_decisions (
  id uuid primary key default gen_random_uuid(),
  quote_id uuid not null unique references public.commercial_custom_development_quotes(id) on delete restrict,
  decided_by uuid not null references auth.users(id) on delete restrict,
  decision text not null check (decision in ('accepted','rejected')),
  comment text not null default '',
  decided_at timestamptz not null default now()
);

create table if not exists public.commercial_custom_development_comments (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.commercial_custom_development_requests(id) on delete restrict,
  author_id uuid not null references auth.users(id) on delete restrict,
  visibility text not null default 'customer' check (visibility in ('customer','internal')),
  body text not null check (char_length(btrim(body)) between 1 and 4000),
  created_at timestamptz not null default now()
);

create index if not exists commercial_custom_development_comments_request_idx
  on public.commercial_custom_development_comments (request_id, created_at);

create table if not exists public.commercial_custom_development_events (
  id bigint generated always as identity primary key,
  request_id uuid not null references public.commercial_custom_development_requests(id) on delete restrict,
  organization_id uuid not null references public.organizations(id) on delete restrict,
  actor_id uuid references auth.users(id) on delete set null,
  event_type text not null,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index if not exists commercial_custom_development_events_request_idx
  on public.commercial_custom_development_events (request_id, created_at);

alter table public.commercial_custom_development_requests enable row level security;
alter table public.commercial_custom_development_quotes enable row level security;
alter table public.commercial_custom_development_quote_decisions enable row level security;
alter table public.commercial_custom_development_comments enable row level security;
alter table public.commercial_custom_development_events enable row level security;

drop policy if exists commercial_custom_requests_select on public.commercial_custom_development_requests;
create policy commercial_custom_requests_select
  on public.commercial_custom_development_requests for select to authenticated
  using (private.is_platform_admin() or private.is_org_member(organization_id));

drop policy if exists commercial_custom_requests_insert on public.commercial_custom_development_requests;
create policy commercial_custom_requests_insert
  on public.commercial_custom_development_requests for insert to authenticated
  with check (
    created_by = (select auth.uid())
    and private.has_org_role(organization_id, array['owner','admin']::text[])
  );

drop policy if exists commercial_custom_requests_update_owner on public.commercial_custom_development_requests;
create policy commercial_custom_requests_update_owner
  on public.commercial_custom_development_requests for update to authenticated
  using (private.is_platform_admin())
  with check (private.is_platform_admin());

drop policy if exists commercial_custom_quotes_select on public.commercial_custom_development_quotes;
create policy commercial_custom_quotes_select
  on public.commercial_custom_development_quotes for select to authenticated
  using (
    private.is_platform_admin()
    or exists (
      select 1 from public.commercial_custom_development_requests r
      where r.id = request_id and private.is_org_member(r.organization_id)
    )
  );

drop policy if exists commercial_custom_quotes_insert_owner on public.commercial_custom_development_quotes;
create policy commercial_custom_quotes_insert_owner
  on public.commercial_custom_development_quotes for insert to authenticated
  with check (private.is_platform_admin() and created_by = (select auth.uid()));

drop policy if exists commercial_custom_decisions_select on public.commercial_custom_development_quote_decisions;
create policy commercial_custom_decisions_select
  on public.commercial_custom_development_quote_decisions for select to authenticated
  using (
    private.is_platform_admin()
    or exists (
      select 1
      from public.commercial_custom_development_quotes q
      join public.commercial_custom_development_requests r on r.id = q.request_id
      where q.id = quote_id and private.is_org_member(r.organization_id)
    )
  );

drop policy if exists commercial_custom_decisions_insert on public.commercial_custom_development_quote_decisions;
create policy commercial_custom_decisions_insert
  on public.commercial_custom_development_quote_decisions for insert to authenticated
  with check (
    decided_by = (select auth.uid())
    and exists (
      select 1
      from public.commercial_custom_development_quotes q
      join public.commercial_custom_development_requests r on r.id = q.request_id
      where q.id = quote_id
        and private.has_org_role(r.organization_id, array['owner','admin']::text[])
        and (q.valid_until is null or q.valid_until >= now())
    )
  );

drop policy if exists commercial_custom_comments_select on public.commercial_custom_development_comments;
create policy commercial_custom_comments_select
  on public.commercial_custom_development_comments for select to authenticated
  using (
    private.is_platform_admin()
    or (
      visibility = 'customer'
      and exists (
        select 1 from public.commercial_custom_development_requests r
        where r.id = request_id and private.is_org_member(r.organization_id)
      )
    )
  );

drop policy if exists commercial_custom_comments_insert on public.commercial_custom_development_comments;
create policy commercial_custom_comments_insert
  on public.commercial_custom_development_comments for insert to authenticated
  with check (
    author_id = (select auth.uid())
    and (
      private.is_platform_admin()
      or (
        visibility = 'customer'
        and exists (
          select 1 from public.commercial_custom_development_requests r
          where r.id = request_id
            and private.has_org_role(r.organization_id, array['owner','admin']::text[])
        )
      )
    )
  );

drop policy if exists commercial_custom_events_select on public.commercial_custom_development_events;
create policy commercial_custom_events_select
  on public.commercial_custom_development_events for select to authenticated
  using (private.is_platform_admin() or private.is_org_member(organization_id));

grant select, insert on public.commercial_custom_development_requests to authenticated;
grant update (status, reviewed_by, reviewed_at, updated_at) on public.commercial_custom_development_requests to authenticated;
grant select, insert on public.commercial_custom_development_quotes to authenticated;
grant select, insert on public.commercial_custom_development_quote_decisions to authenticated;
grant select, insert on public.commercial_custom_development_comments to authenticated;
grant select on public.commercial_custom_development_events to authenticated;

create or replace function private.log_commercial_custom_development_event()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_request_id uuid;
  v_org_id uuid;
  v_actor uuid := auth.uid();
  v_type text;
  v_details jsonb := '{}'::jsonb;
begin
  if tg_table_name = 'commercial_custom_development_requests' then
    v_request_id := new.id;
    v_org_id := new.organization_id;
    if tg_op = 'INSERT' then
      v_type := 'request_submitted';
      v_details := jsonb_build_object('status', new.status, 'title', new.title);
    elsif old.status is distinct from new.status then
      v_type := 'request_status_changed';
      v_details := jsonb_build_object('from', old.status, 'to', new.status);
    else
      return new;
    end if;
  elsif tg_table_name = 'commercial_custom_development_quotes' then
    v_request_id := new.request_id;
    select organization_id into v_org_id from public.commercial_custom_development_requests where id = v_request_id;
    v_type := 'quote_issued';
    v_details := jsonb_build_object('quote_id', new.id, 'version', new.version, 'price', new.price, 'currency', new.currency);
  elsif tg_table_name = 'commercial_custom_development_quote_decisions' then
    select q.request_id, r.organization_id into v_request_id, v_org_id
    from public.commercial_custom_development_quotes q
    join public.commercial_custom_development_requests r on r.id = q.request_id
    where q.id = new.quote_id;
    v_type := 'quote_decision_recorded';
    v_details := jsonb_build_object('quote_id', new.quote_id, 'decision', new.decision);
  elsif tg_table_name = 'commercial_custom_development_comments' then
    v_request_id := new.request_id;
    select organization_id into v_org_id from public.commercial_custom_development_requests where id = v_request_id;
    v_type := 'comment_added';
    v_details := jsonb_build_object('comment_id', new.id, 'visibility', new.visibility);
  else
    return new;
  end if;

  insert into public.commercial_custom_development_events(request_id, organization_id, actor_id, event_type, details)
  values (v_request_id, v_org_id, v_actor, v_type, v_details);
  return new;
end;
$$;

revoke all on function private.log_commercial_custom_development_event() from public, anon, authenticated;

drop trigger if exists commercial_custom_request_insert_event on public.commercial_custom_development_requests;
create trigger commercial_custom_request_insert_event
  after insert on public.commercial_custom_development_requests
  for each row execute function private.log_commercial_custom_development_event();

drop trigger if exists commercial_custom_request_status_event on public.commercial_custom_development_requests;
create trigger commercial_custom_request_status_event
  after update of status on public.commercial_custom_development_requests
  for each row execute function private.log_commercial_custom_development_event();

drop trigger if exists commercial_custom_quote_event on public.commercial_custom_development_quotes;
create trigger commercial_custom_quote_event
  after insert on public.commercial_custom_development_quotes
  for each row execute function private.log_commercial_custom_development_event();

drop trigger if exists commercial_custom_decision_event on public.commercial_custom_development_quote_decisions;
create trigger commercial_custom_decision_event
  after insert on public.commercial_custom_development_quote_decisions
  for each row execute function private.log_commercial_custom_development_event();

drop trigger if exists commercial_custom_comment_event on public.commercial_custom_development_comments;
create trigger commercial_custom_comment_event
  after insert on public.commercial_custom_development_comments
  for each row execute function private.log_commercial_custom_development_event();
