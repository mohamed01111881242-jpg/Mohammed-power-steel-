-- Run after the disposable full migration replay.
begin;

do $sports_feature$
begin
  if not exists (
    select 1 from public.platform_feature_controls
    where feature_key = 'sports_bookings' and enabled = false
  ) then
    raise exception 'TEST_FAILURE: sports_bookings must exist and start disabled';
  end if;

  if public.platform_feature_is_enabled('sports_bookings') then
    raise exception 'TEST_FAILURE: sports_bookings unexpectedly enabled by default';
  end if;

  if public.platform_feature_is_enabled('unknown_sports_feature') then
    raise exception 'TEST_FAILURE: unknown feature keys must remain disabled';
  end if;
end;
$sports_feature$;

update public.platform_feature_controls
set enabled = true
where feature_key = 'sports_bookings';

do $sports_feature_enabled$
begin
  if not public.platform_feature_is_enabled('sports_bookings') then
    raise exception 'TEST_FAILURE: explicit sports_bookings enable was not respected';
  end if;
end;
$sports_feature_enabled$;

rollback;
