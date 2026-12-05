-- Fix shared location-history trigger for free and company courier presence rows.
-- platform_courier_presence has no organization_id column.
create or replace function public.capture_admin_courier_location_history()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_organization_id uuid;
  v_courier_type text;
begin
  if new.current_latitude is not null
     and new.current_longitude is not null
     and (tg_op = 'INSERT'
          or new.current_latitude is distinct from old.current_latitude
          or new.current_longitude is distinct from old.current_longitude) then
    v_organization_id := nullif(to_jsonb(new)->>'organization_id', '')::uuid;
    v_courier_type := case
      when tg_table_name = 'delivery_courier_presence' then 'company'
      else 'free'
    end;
    insert into public.admin_courier_location_history
      (courier_user_id, organization_id, courier_type, latitude, longitude, city, recorded_at)
    values
      (new.user_id, v_organization_id, v_courier_type,
       new.current_latitude, new.current_longitude, new.current_city,
       coalesce(new.last_seen_at, now()));
  end if;
  return new;
end
$function$;
