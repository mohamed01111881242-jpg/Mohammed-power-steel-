-- PROPOSAL ONLY — depends on sports-first-booking-engine-v1-proposal-2026-12-25.sql.
-- Management RPC layer. Do not apply until the core proposal is compiled and tested
-- in an isolated PostgreSQL database and the activity-code mapping is approved.

create or replace function public.booking_owner_register_provider(
  p_organization_id uuid,
  p_activity_code text,
  p_timezone text default 'Africa/Cairo',
  p_cancellation_policy jsonb default '{"customer_cancel_cutoff_minutes":0}'::jsonb
) returns uuid
language plpgsql security definer set search_path=''
as $function$
declare
  v_provider_id uuid;
  v_account_type text;
  v_specialty_ok boolean;
begin
  if (select auth.uid()) is null then
    raise exception 'Sign in is required' using errcode='42501';
  end if;
  if p_organization_id is null
     or p_activity_code is null or p_activity_code not in ('sports_venue','clinic','salon','hotel','event_hall','rental')
     or p_timezone is null
     or not exists(select 1 from pg_catalog.pg_timezone_names where name=p_timezone)
     or jsonb_typeof(coalesce(p_cancellation_policy,'{"customer_cancel_cutoff_minutes":0}'::jsonb))<>'object'
     or not (coalesce(p_cancellation_policy,'{"customer_cancel_cutoff_minutes":0}'::jsonb) ? 'customer_cancel_cutoff_minutes')
     or jsonb_typeof(coalesce(p_cancellation_policy,'{"customer_cancel_cutoff_minutes":0}'::jsonb)->'customer_cancel_cutoff_minutes')<>'number'
     or not (case
       when (coalesce(p_cancellation_policy,'{"customer_cancel_cutoff_minutes":0}'::jsonb)->>'customer_cancel_cutoff_minutes') ~ '^(0|[1-9][0-9]{0,4})$'
       then (coalesce(p_cancellation_policy,'{"customer_cancel_cutoff_minutes":0}'::jsonb)->>'customer_cancel_cutoff_minutes')::integer between 0 and 10080
       else false
     end) then
    raise exception 'Invalid booking provider configuration';
  end if;
  if not private.has_org_role(p_organization_id,array['owner','admin']) then
    raise exception 'Organization owner or admin access required' using errcode='42501';
  end if;

  select o.account_type,
    exists(
      select 1 from unnest(o.specialties) s
      where lower(trim(s)) in ('sports_venue','sports venue','ملعب','ملاعب','منشأة رياضية')
    )
  into v_account_type,v_specialty_ok
  from public.organizations o where o.id=p_organization_id;

  if not found then raise exception 'Organization not found'; end if;
  if p_activity_code='sports_venue'
     and (v_account_type not in ('company','workshop') or not v_specialty_ok) then
    raise exception 'The organization must be registered with a sports venue specialty';
  end if;

  insert into public.booking_providers(
    organization_id,activity_code,timezone,status,cancellation_policy,created_by
  ) values (
    p_organization_id,p_activity_code,p_timezone,'draft',
    coalesce(p_cancellation_policy,'{"customer_cancel_cutoff_minutes":0}'::jsonb),(select auth.uid())
  )
  on conflict(organization_id) do update
    set activity_code=excluded.activity_code,
        timezone=excluded.timezone,
        cancellation_policy=excluded.cancellation_policy,
        updated_at=now()
  returning id into v_provider_id;

  return v_provider_id;
end;
$function$;

create or replace function public.booking_owner_save_resource(
  p_provider_id uuid,
  p_resource_id uuid,
  p_resource_name text,
  p_resource_kind text,
  p_capacity integer default 1,
  p_slot_increment_minutes integer default 30,
  p_buffer_minutes integer default 0,
  p_metadata jsonb default '{}'::jsonb,
  p_is_active boolean default false
) returns uuid
language plpgsql security definer set search_path=''
as $function$
declare
  v_org_id uuid;
  v_activity_code text;
  v_resource_id uuid;
begin
  if (select auth.uid()) is null then raise exception 'Sign in is required' using errcode='42501'; end if;
  select organization_id,activity_code into v_org_id,v_activity_code
  from public.booking_providers where id=p_provider_id;
  if not found then raise exception 'Booking provider not found'; end if;
  if not private.has_org_role(v_org_id,array['owner','admin','manager']) then
    raise exception 'Venue manager access required' using errcode='42501';
  end if;
  if nullif(btrim(coalesce(p_resource_name,'')),'') is null
     or char_length(btrim(p_resource_name))>120
     or p_resource_kind is null
     or p_capacity not between 1 and 500
     or p_slot_increment_minutes <> 30
     or p_buffer_minutes not between 0 and 120
     or jsonb_typeof(coalesce(p_metadata,'{}'::jsonb))<>'object' then
    raise exception 'Invalid booking resource details';
  end if;
  if v_activity_code='sports_venue'
     and p_resource_kind not in ('sports_field','football_pitch','padel_court','tennis_court') then
    raise exception 'Resource type is not valid for a sports venue';
  end if;
  if coalesce(p_is_active,false) and (
       not exists(select 1 from public.booking_resource_hours h where h.resource_id=p_resource_id)
       or not exists(select 1 from public.booking_price_rules pr where pr.resource_id=p_resource_id and pr.is_active)
     ) and p_resource_id is not null then
    raise exception 'Add operating hours and at least one active price rule before activating this resource';
  end if;
  if p_resource_id is null and coalesce(p_is_active,false) then
    raise exception 'Create the resource inactive, then add its hours and prices before activation';
  end if;

  if p_resource_id is null then
    insert into public.booking_resources(
      provider_id,resource_name,resource_kind,capacity,slot_increment_minutes,
      buffer_minutes,metadata,is_active
    ) values (
      p_provider_id,btrim(p_resource_name),p_resource_kind,p_capacity,
      p_slot_increment_minutes,p_buffer_minutes,coalesce(p_metadata,'{}'::jsonb),coalesce(p_is_active,false)
    ) returning id into v_resource_id;
  else
    update public.booking_resources
    set resource_name=btrim(p_resource_name),resource_kind=p_resource_kind,
        capacity=p_capacity,slot_increment_minutes=p_slot_increment_minutes,
        buffer_minutes=p_buffer_minutes,metadata=coalesce(p_metadata,'{}'::jsonb),
        is_active=coalesce(p_is_active,false),updated_at=now()
    where id=p_resource_id and provider_id=p_provider_id
    returning id into v_resource_id;
    if v_resource_id is null then raise exception 'Resource not found for this provider'; end if;
  end if;
  return v_resource_id;
end;
$function$;

create or replace function public.booking_owner_save_hours(
  p_resource_id uuid,
  p_weekday smallint,
  p_opens_at time,
  p_closes_at time,
  p_is_closed boolean default false
) returns uuid
language plpgsql security definer set search_path=''
as $function$
declare
  v_org_id uuid;
  v_id uuid;
begin
  if (select auth.uid()) is null then raise exception 'Sign in is required' using errcode='42501'; end if;
  select p.organization_id into v_org_id
  from public.booking_resources r
  join public.booking_providers p on p.id=r.provider_id
  where r.id=p_resource_id;
  if not found or not private.has_org_role(v_org_id,array['owner','admin','manager']) then
    raise exception 'Venue manager access required' using errcode='42501';
  end if;
  if p_weekday is null or p_weekday not between 0 and 6 or p_opens_at is null or p_closes_at is null
     or (not coalesce(p_is_closed,false) and p_opens_at>=p_closes_at) then
    raise exception 'Invalid weekly hours';
  end if;
  insert into public.booking_resource_hours(resource_id,weekday,opens_at,closes_at,is_closed)
  values(p_resource_id,p_weekday,p_opens_at,p_closes_at,coalesce(p_is_closed,false))
  on conflict(resource_id,weekday) do update
    set opens_at=excluded.opens_at,closes_at=excluded.closes_at,is_closed=excluded.is_closed
  returning id into v_id;
  return v_id;
end;
$function$;

create or replace function public.booking_owner_save_exception(
  p_resource_id uuid,
  p_exception_date date,
  p_is_closed boolean,
  p_opens_at time default null,
  p_closes_at time default null,
  p_note text default null
) returns uuid
language plpgsql security definer set search_path=''
as $function$
declare
  v_org_id uuid;
  v_id uuid;
begin
  if (select auth.uid()) is null then raise exception 'Sign in is required' using errcode='42501'; end if;
  select p.organization_id into v_org_id
  from public.booking_resources r
  join public.booking_providers p on p.id=r.provider_id
  where r.id=p_resource_id;
  if not found or not private.has_org_role(v_org_id,array['owner','admin','manager']) then
    raise exception 'Venue manager access required' using errcode='42501';
  end if;
  if p_exception_date is null or (not coalesce(p_is_closed,false)
     and (p_opens_at is null or p_closes_at is null or p_opens_at>=p_closes_at))
     or char_length(coalesce(p_note,''))>500 then
    raise exception 'Invalid date exception';
  end if;
  insert into public.booking_resource_exceptions(
    resource_id,exception_date,opens_at,closes_at,is_closed,note
  ) values (
    p_resource_id,p_exception_date,p_opens_at,p_closes_at,
    coalesce(p_is_closed,false),nullif(btrim(p_note),'')
  )
  on conflict(resource_id,exception_date) do update
    set opens_at=excluded.opens_at,closes_at=excluded.closes_at,
        is_closed=excluded.is_closed,note=excluded.note
  returning id into v_id;
  return v_id;
end;
$function$;

create or replace function public.booking_owner_save_price_rule(
  p_resource_id uuid,
  p_rule_id uuid,
  p_weekday smallint,
  p_starts_at time,
  p_ends_at time,
  p_hourly_rate numeric,
  p_min_duration_minutes integer default 30,
  p_max_duration_minutes integer default 180,
  p_priority integer default 0
) returns uuid
language plpgsql security definer set search_path=''
as $function$
declare
  v_org_id uuid;
  v_id uuid;
begin
  if (select auth.uid()) is null then raise exception 'Sign in is required' using errcode='42501'; end if;
  select p.organization_id into v_org_id
  from public.booking_resources r
  join public.booking_providers p on p.id=r.provider_id
  where r.id=p_resource_id;
  if not found or not private.has_org_role(v_org_id,array['owner','admin','manager']) then
    raise exception 'Venue manager access required' using errcode='42501';
  end if;
  if p_weekday is not null and p_weekday not between 0 and 6
     or p_starts_at is null or p_ends_at is null or p_starts_at>=p_ends_at
     or p_hourly_rate is null or p_hourly_rate<0
     or p_min_duration_minutes is null or p_min_duration_minutes not between 30 and 180
     or mod(p_min_duration_minutes,30)<>0
     or p_max_duration_minutes is null or p_max_duration_minutes not between p_min_duration_minutes and 180
     or mod(p_max_duration_minutes,30)<>0 then
    raise exception 'Invalid booking price rule';
  end if;
  if p_rule_id is null then
    insert into public.booking_price_rules(
      resource_id,weekday,starts_at,ends_at,hourly_rate,
      min_duration_minutes,max_duration_minutes,priority,is_active
    ) values (
      p_resource_id,p_weekday,p_starts_at,p_ends_at,p_hourly_rate,
      p_min_duration_minutes,p_max_duration_minutes,coalesce(p_priority,0),true
    ) returning id into v_id;
  else
    update public.booking_price_rules
    set weekday=p_weekday,starts_at=p_starts_at,ends_at=p_ends_at,
        hourly_rate=p_hourly_rate,min_duration_minutes=p_min_duration_minutes,
        max_duration_minutes=p_max_duration_minutes,priority=coalesce(p_priority,0),
        is_active=true
    where id=p_rule_id and resource_id=p_resource_id
    returning id into v_id;
    if v_id is null then raise exception 'Price rule not found for this resource'; end if;
  end if;
  return v_id;
end;
$function$;


create or replace function public.booking_owner_set_provider_status(
  p_provider_id uuid,
  p_status text
) returns jsonb
language plpgsql security definer set search_path=''
as $function$
declare
  v_org_id uuid;
begin
  if (select auth.uid()) is null then raise exception 'Sign in is required' using errcode='42501'; end if;
  if p_status is null or p_status not in ('draft','active','suspended') then
    raise exception 'Invalid booking provider status';
  end if;
  select organization_id into v_org_id
  from public.booking_providers where id=p_provider_id;
  if not found then raise exception 'Booking provider not found'; end if;
  if not private.has_org_role(v_org_id,array['owner','admin']) then
    raise exception 'Organization owner or admin access required' using errcode='42501';
  end if;
  if p_status='active' and (
    not exists(select 1 from public.organizations o where o.id=v_org_id and o.is_listed and o.is_verified)
    or not exists(
      select 1 from public.booking_resources r
      where r.provider_id=p_provider_id and r.is_active
        and exists(select 1 from public.booking_resource_hours h where h.resource_id=r.id)
        and exists(select 1 from public.booking_price_rules pr where pr.resource_id=r.id and pr.is_active)
    )
    or exists(
      select 1 from public.booking_resources r
      where r.provider_id=p_provider_id and r.is_active
        and (not exists(select 1 from public.booking_resource_hours h where h.resource_id=r.id)
          or not exists(select 1 from public.booking_price_rules pr where pr.resource_id=r.id and pr.is_active))
    )
  ) then
    raise exception 'Provider activation requires a verified listed organization and complete active resource hours and prices';
  end if;
  update public.booking_providers
  set status=p_status,updated_at=now()
  where id=p_provider_id;
  return jsonb_build_object('provider_id',p_provider_id,'status',p_status);
end;
$function$;

revoke all on function public.booking_owner_register_provider(uuid,text,text,jsonb) from public,anon;
revoke all on function public.booking_owner_save_resource(uuid,uuid,text,text,integer,integer,integer,jsonb,boolean) from public,anon;
revoke all on function public.booking_owner_save_hours(uuid,smallint,time,time,boolean) from public,anon;
revoke all on function public.booking_owner_save_exception(uuid,date,boolean,time,time,text) from public,anon;
revoke all on function public.booking_owner_save_price_rule(uuid,uuid,smallint,time,time,numeric,integer,integer,integer) from public,anon;

revoke all on function public.booking_owner_set_provider_status(uuid,text) from public,anon;
grant execute on function public.booking_owner_set_provider_status(uuid,text) to authenticated;
grant execute on function public.booking_owner_register_provider(uuid,text,text,jsonb) to authenticated;
grant execute on function public.booking_owner_save_resource(uuid,uuid,text,text,integer,integer,integer,jsonb,boolean) to authenticated;
grant execute on function public.booking_owner_save_hours(uuid,smallint,time,time,boolean) to authenticated;
grant execute on function public.booking_owner_save_exception(uuid,date,boolean,time,time,text) to authenticated;
grant execute on function public.booking_owner_save_price_rule(uuid,uuid,smallint,time,time,numeric,integer,integer,integer) to authenticated;
