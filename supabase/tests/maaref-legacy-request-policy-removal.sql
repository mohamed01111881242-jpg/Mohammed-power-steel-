do $$
begin
  if exists (
    select 1 from pg_policies
    where schemaname='public'
      and tablename='service_requests'
      and policyname='request_select_public_or_member'
  ) then
    raise exception 'legacy permissive request policy still exists';
  end if;
  if not exists (
    select 1 from pg_policies
    where schemaname='public'
      and tablename='service_requests'
      and policyname='request_select_provider_marketplace'
  ) then
    raise exception 'provider marketplace policy unexpectedly missing';
  end if;
end $$;
select 'Legacy permissive service-request policy removed' as result;
