-- Read-only administrator view over the existing Marsoul delivery event stream.
-- No new event writes, financial mutations, or production changes are introduced here.
create or replace function public.marsoul_admin_list_event_log()
returns table(
  event_id uuid,
  job_id uuid,
  actor_user_id uuid,
  actor_label text,
  event_type text,
  event_details jsonb,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if (select auth.uid()) is null
     or not coalesce((select private.is_platform_admin()), false) then
    raise exception 'Platform administrator access required'
      using errcode = '42501';
  end if;

  return query
  select
    e.id,
    e.job_id,
    e.actor_user_id,
    coalesce(
      nullif(trim(p.display_name), ''),
      nullif(trim(u.raw_user_meta_data ->> 'full_name'), ''),
      nullif(trim(u.email), ''),
      case when e.actor_user_id is not null then left(e.actor_user_id::text, 8) end,
      'النظام'
    ),
    e.event_type,
    e.details,
    e.created_at
  from public.marsoul_delivery_events e
  left join public.marsoul_courier_profiles p on p.user_id = e.actor_user_id
  left join auth.users u on u.id = e.actor_user_id
  order by e.created_at desc, e.id desc
  limit 250;
end;
$function$;

revoke all on function public.marsoul_admin_list_event_log() from public, anon;
grant execute on function public.marsoul_admin_list_event_log() to authenticated;
