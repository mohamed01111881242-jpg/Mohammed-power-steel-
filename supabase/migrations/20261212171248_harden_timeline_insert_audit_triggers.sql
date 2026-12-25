-- Make timeline audit triggers safe for INSERT events without referencing OLD.
create or replace function private.audit_offer_timeline()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op='INSERT' then
    insert into public.service_request_timeline(request_id,event_type,new_status,actor_user_id,event_details)
    values(new.request_id,'offer_submitted',new.status,coalesce(auth.uid(),new.created_by),
      jsonb_build_object('offer_id',new.id,'provider_organization_id',new.provider_organization_id,
        'price',new.price,'estimated_days',new.estimated_days));
  elsif old.status is distinct from new.status then
    insert into public.service_request_timeline(request_id,event_type,old_status,new_status,actor_user_id,event_details)
    values(new.request_id,'offer_status_changed',old.status,new.status,coalesce(auth.uid(),new.created_by),
      jsonb_build_object('offer_id',new.id,'provider_organization_id',new.provider_organization_id,
        'price',new.price,'estimated_days',new.estimated_days));
  end if;
  return new;
end; $$;

create or replace function private.audit_agreement_timeline()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_request_id uuid; v_changed boolean := false;
begin
  select ns.request_id into v_request_id from public.negotiation_sessions ns where ns.id=new.session_id;
  if v_request_id is null then return new; end if;
  if tg_op='INSERT' then
    v_changed := true;
  else
    v_changed := old.status is distinct from new.status
      or old.customer_approved_at is distinct from new.customer_approved_at
      or old.provider_approved_at is distinct from new.provider_approved_at
      or old.agreed_at is distinct from new.agreed_at;
  end if;
  if v_changed then
    insert into public.service_request_timeline(request_id,event_type,old_status,new_status,actor_user_id,event_details)
    values(v_request_id,case when tg_op='INSERT' then 'agreement_created' else 'agreement_updated' end,
      case when tg_op='UPDATE' then old.status else null end,new.status,auth.uid(),
      jsonb_build_object('agreement_id',new.id,'customer_approved',new.customer_approved_at is not null,
        'provider_approved',new.provider_approved_at is not null,'agreed',new.agreed_at is not null));
  end if;
  return new;
end; $$;

create or replace function private.audit_restaurant_delivery_dispatch_timeline()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op='INSERT' then
    insert into public.service_request_timeline(request_id,event_type,new_status,actor_user_id,event_details)
    values(new.delivery_request_id,'delivery_company_notified',new.status,coalesce(auth.uid(),new.responded_by),
      jsonb_build_object('dispatch_id',new.id,'delivery_organization_id',new.delivery_organization_id,
        'partner_priority',new.partner_priority,'offer_id',new.offer_id));
  elsif old.status is distinct from new.status then
    insert into public.service_request_timeline(request_id,event_type,old_status,new_status,actor_user_id,event_details)
    values(new.delivery_request_id,'delivery_company_response',old.status,new.status,coalesce(auth.uid(),new.responded_by),
      jsonb_build_object('dispatch_id',new.id,'delivery_organization_id',new.delivery_organization_id,
        'partner_priority',new.partner_priority,'offer_id',new.offer_id));
  end if;
  return new;
end; $$;
