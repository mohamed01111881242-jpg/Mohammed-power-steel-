
create table if not exists public.provider_reviews (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.service_requests(id) on delete restrict,
  provider_organization_id uuid not null references public.organizations(id) on delete restrict,
  reviewer_user_id uuid not null references auth.users(id) on delete restrict,
  rating smallint not null check (rating between 1 and 5),
  review_text text not null default '' check (char_length(review_text) <= 1200),
  is_approved boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (request_id, reviewer_user_id, provider_organization_id)
);

create index if not exists provider_reviews_org_approved_created_idx
  on public.provider_reviews (provider_organization_id, created_at desc)
  where is_approved = true;
create index if not exists provider_reviews_request_idx
  on public.provider_reviews (request_id);

alter table public.provider_reviews enable row level security;

create policy provider_reviews_public_read_approved
  on public.provider_reviews for select to authenticated
  using (is_approved = true);

create policy provider_reviews_insert_verified_customer
  on public.provider_reviews for insert to authenticated
  with check (
    reviewer_user_id = auth.uid()
    and is_approved = false
    and exists (
      select 1 from public.service_requests r
      where r.id = request_id
        and r.created_by = auth.uid()
        and r.status = 'completed'
        and exists (
          select 1 from public.offers o
          where o.request_id = r.id
            and o.provider_organization_id = provider_reviews.provider_organization_id
            and o.status = 'accepted'
        )
    )
  );

create policy provider_reviews_admin_moderate
  on public.provider_reviews for update to authenticated
  using (private.is_platform_admin())
  with check (private.is_platform_admin());

grant select, insert on public.provider_reviews to authenticated;
grant update on public.provider_reviews to authenticated;
