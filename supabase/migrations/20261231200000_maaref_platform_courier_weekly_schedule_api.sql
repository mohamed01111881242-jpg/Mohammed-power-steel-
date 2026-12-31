-- Public authenticated API for the already-existing private weekly schedule validator.
-- No schedule is activated by this RPC; it only submits the courier's proposed weekly availability.
begin;

create or replace function public.submit_my_platform_courier_weekly_schedule(
  p_week_start date,
  p_week_end date,
  p_timezone text,
  p_shifts jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if (select auth.uid()) is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  return private.submit_my_platform_courier_weekly_schedule(
    p_week_start,
    p_week_end,
    p_timezone,
    p_shifts
  );
end;
$function$;

revoke all on function public.submit_my_platform_courier_weekly_schedule(date,date,text,jsonb)
  from public, anon;
grant execute on function public.submit_my_platform_courier_weekly_schedule(date,date,text,jsonb)
  to authenticated;

comment on function public.submit_my_platform_courier_weekly_schedule(date,date,text,jsonb)
  is 'Authenticated API for submitting a platform courier weekly availability proposal; approval and presence activation remain separate.';

commit;
