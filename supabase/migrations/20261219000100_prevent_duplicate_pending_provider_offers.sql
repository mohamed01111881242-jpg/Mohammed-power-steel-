-- Prevent concurrent duplicate pending offers without blocking a provider
-- from submitting a fresh offer after a previous offer was rejected or withdrawn.
-- This migration intentionally aborts if existing pending duplicates are found;
-- review and resolve those records before retrying rather than deleting history.
do $$
begin
  if exists (
    select 1
    from public.offers
    where status = 'submitted'
    group by request_id, provider_organization_id
    having count(*) > 1
  ) then
    raise exception
      'Duplicate submitted offers exist for the same request/provider. Resolve them safely before applying this migration.';
  end if;
end;
$$;

create unique index if not exists offers_one_submitted_per_request_provider_uidx
  on public.offers (request_id, provider_organization_id)
  where status = 'submitted';

comment on index public.offers_one_submitted_per_request_provider_uidx is
  'Allows one pending offer per provider/request; rejected and withdrawn offers remain in history and may be followed by a new submission.';
