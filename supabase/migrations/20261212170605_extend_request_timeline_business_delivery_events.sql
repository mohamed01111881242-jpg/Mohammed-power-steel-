-- Extend the request timeline to cover commercial and delivery workflow events.
create or replace function private.audit_offer_timeline()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare v_event text;
begin
  v_event := case when tg_op = 'INSERT' then 'offer_submitted' else 'offer_status_changed' end;
  if tg_op = 'INSERT' or old.status is distinct from new.status then
    insert into public.service_request_timeline
      (request_id,event_type,old_status,new_status,actor_user_id,event_details)
    values
      (new.request_id,v_event,
       case when tg_op='UPDATE' then old.status else null end,
       new.status,coalesce(auth.uid(),new.created_by),
       jsonb_build_object('offer_id',new.id,'provider_organization_id',new.provider_organization_id,
         'price',new.price,'estimated_days',new.estimated_days));
  end if;
  return new;
end;
$$;

create or replace function private.audit_agreement_timeline()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare v_request_id uuid; v_changed boolean;
begin
  select ns.request_id into v_request_id
  from public.negotiation_sessions ns where ns.id=new.session_id;
  if v_request_id is null then return new; end if;
  v_changed := tg_op='INSERT'
    or old.status is distinct from new.status
    or old.customer_approved_at is distinct from new.customer_approved_at
    or old.provider_approved_at is distinct from new.provider_approved_at
    or old.agreed_at is distinct from new.agreed_at;
  if v_changed then
    insert into public.service_request_timeline
      (request_id,event_type,old_status,new_status,actor_user_id,event_details)
    values
      (v_request_id,
       case when tg_op='INSERT' then 'agreement_created' else 'agreement_updated' end,
       case when tg_op='UPDATE' then old.status else null end,
       new.status,auth.uid(),
       jsonb_build_object('agreement_id',new.id,'customer_approved',new.customer_approved_at is not null,
         'provider_approved',new.provider_approved_at is not null,'agreed',new.agreed_at is not null));
  end if;
  return new;
end;
$$;

create or replace function private.audit_restaurant_delivery_dispatch_timeline()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op='INSERT' or old.status is distinct from new.status then
    insert into public.service_request_timeline
      (request_id,event_type,old_status,new_status,actor_user_id,event_details)
    values
      (new.delivery_request_id,
       case when tg_op='INSERT' then 'delivery_company_notified' else 'delivery_company_response' end,
       case when tg_op='UPDATE' then old.status else null end,
       new.status,coalesce(auth.uid(),new.responded_by),
       jsonb_build_object('dispatch_id',new.id,'delivery_organization_id',new.delivery_organization_id,
         'partner_priority',new.partner_priority,'offer_id',new.offer_id));
  end if;
  return new;
end;
$$;

create or replace function private.audit_delivery_route_timeline()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.service_request_timeline
    (request_id,event_type,actor_user_id,event_details)
  values
    (new.delivery_request_id,'delivery_route_recorded',coalesce(auth.uid(),new.created_by),
     jsonb_build_object('trip_type',new.trip_type,'dropoff_city',new.dropoff_city,
       'road_distance_meters',new.road_distance_meters,'quoted_delivery_fee_egp',new.quoted_delivery_fee_egp));
  return new;
end;
$$;

drop trigger if exists audit_offer_timeline on public.offers;
create trigger audit_offer_timeline
after insert or update of status on public.offers
for each row execute function private.audit_offer_timeline();

drop trigger if exists audit_agreement_timeline on public.deal_agreements;
create trigger audit_agreement_timeline
after insert or update of status,customer_approved_at,provider_approved_at,agreed_at on public.deal_agreements
for each row execute function private.audit_agreement_timeline();

drop trigger if exists audit_restaurant_delivery_dispatch_timeline on public.restaurant_external_delivery_dispatch;
create trigger audit_restaurant_delivery_dispatch_timeline
after insert or update of status on public.restaurant_external_delivery_dispatch
for each row execute function private.audit_restaurant_delivery_dispatch_timeline();

drop trigger if exists audit_delivery_route_timeline on public.delivery_route_details;
create trigger audit_delivery_route_timeline
after insert on public.delivery_route_details
for each row execute function private.audit_delivery_route_timeline();

revoke all on function private.audit_offer_timeline() from public, anon, authenticated;
revoke all on function private.audit_agreement_timeline() from public, anon, authenticated;
revoke all on function private.audit_restaurant_delivery_dispatch_timeline() from public, anon, authenticated;
revoke all on function private.audit_delivery_route_timeline() from public, anon, authenticated;
