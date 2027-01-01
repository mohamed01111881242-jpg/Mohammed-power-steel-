-- Ensure an individual customer can read their own delivery handoff.
-- Keep organization membership and post-pickup assigned-courier access unchanged.
create or replace function public.get_delivery_handoff(p_delivery_request_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_request public.service_requests%rowtype;
  v_customer_request public.service_requests%rowtype;
  v_customer_request_id uuid;
  v_details public.delivery_handoff_details%rowtype;
  v_allowed boolean := false;
begin
  if (select auth.uid()) is null then
    raise exception 'Sign in is required' using errcode='42501';
  end if;

  select *
    into v_request
    from public.service_requests r
   where r.id=p_delivery_request_id
     and r.request_type='delivery';

  if v_request.id is null then
    raise exception 'Delivery request not found';
  end if;

  v_customer_request_id:=coalesce(v_request.parent_request_id,v_request.id);

  select d.*
    into v_details
    from public.delivery_handoff_details d
   where d.request_id=v_customer_request_id;

  if v_details.request_id is null then
    raise exception 'Customer delivery details are not available yet';
  end if;

  select r.*
    into v_customer_request
    from public.service_requests r
   where r.id=v_details.request_id;

  if v_customer_request.id is null then
    raise exception 'Customer request not found';
  end if;

  -- Individual requester owns the request; organization requester must be a member.
  if v_customer_request.created_by=(select auth.uid())
     or (
       v_customer_request.organization_id is not null
       and private.is_org_member(v_customer_request.organization_id)
     ) then
    v_allowed:=true;
  else
    -- Couriers only receive handoff details after pickup, as before.
    select exists(
      select 1
        from public.delivery_courier_assignments a
       where a.delivery_request_id=p_delivery_request_id
         and a.courier_user_id=(select auth.uid())
         and a.status in ('picked_up','heading_to_customer','delivered')
    ) into v_allowed;
  end if;

  if not v_allowed then
    raise exception 'Customer details are available to the requester or assigned courier after pickup only'
      using errcode='42501';
  end if;

  return jsonb_build_object(
    'contact_name',v_details.contact_name,
    'contact_phone',v_details.contact_phone,
    'dropoff_address',v_details.dropoff_address,
    'dropoff_latitude',v_details.dropoff_latitude,
    'dropoff_longitude',v_details.dropoff_longitude,
    'map_url','https://www.openstreetmap.org/?mlat='||v_details.dropoff_latitude::text||
      '&mlon='||v_details.dropoff_longitude::text||'#map=17/'||
      v_details.dropoff_latitude::text||'/'||v_details.dropoff_longitude::text
  );
end;
$function$;
