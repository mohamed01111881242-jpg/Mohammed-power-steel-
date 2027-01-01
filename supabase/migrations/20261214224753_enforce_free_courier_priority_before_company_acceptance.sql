CREATE OR REPLACE FUNCTION public.respond_external_delivery_request(p_delivery_request_id uuid, p_organization_id uuid, p_accept boolean, p_response_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_dispatch public.restaurant_external_delivery_dispatch%rowtype;
 v_quote public.delivery_route_quotes%rowtype;
 v_offer_id uuid;
 v_user uuid:=(select auth.uid());
 v_fallback jsonb;
begin
 if v_user is null or not private.has_org_role(p_organization_id,array['owner','admin','manager'])
  or not exists(select 1 from public.organizations where id=p_organization_id and account_type='delivery_company') then
  raise exception 'Delivery company manager access required' using errcode='42501';
 end if;
 perform 1 from public.service_requests where id=p_delivery_request_id and request_type='delivery' for update;
 if not found then raise exception 'Delivery request not found'; end if;
 select * into v_dispatch from public.restaurant_external_delivery_dispatch
 where delivery_request_id=p_delivery_request_id and delivery_organization_id=p_organization_id for update;
 if v_dispatch.id is null then raise exception 'This restaurant has not assigned the request to your company'; end if;
 if v_dispatch.status<>'pending' then return jsonb_build_object('state',v_dispatch.status,'offer_id',v_dispatch.offer_id); end if;
 if exists(select 1 from public.restaurant_external_delivery_dispatch where delivery_request_id=p_delivery_request_id and status='accepted') then
  update public.restaurant_external_delivery_dispatch set status='cancelled',updated_at=now() where id=v_dispatch.id and status='pending';
  return jsonb_build_object('state','already_accepted_by_another_company');
 end if;
 if not p_accept then
  update public.restaurant_external_delivery_dispatch set status='rejected',responded_by=v_user,responded_at=now(),
   response_notes=nullif(left(trim(coalesce(p_response_notes,'')),1000),''),updated_at=now() where id=v_dispatch.id;
  -- After a rejection, the next eligible partner keeps priority. Free-courier fallback starts only after partner queue is exhausted.
  v_fallback:=private.dispatch_ready_restaurant_food_order(p_delivery_request_id);
  return jsonb_build_object('state','rejected','fallback',v_fallback);
 end if;
 -- Before a company can accept, give any eligible free Maaref courier the first chance.
 v_fallback:=private.dispatch_ready_restaurant_food_order(p_delivery_request_id);
 if v_fallback->>'state' in ('offered','waiting','platform_assignment_active','company_assignment_active','company_partner_lane') then
  return jsonb_build_object('state','free_courier_priority','dispatch',v_fallback);
 end if;
 select * into v_quote from public.delivery_route_quotes
 where delivery_request_id=p_delivery_request_id and organization_id=p_organization_id and quote_expires_at>now()
 order by quote_created_at desc limit 1;
 if v_quote.id is null then raise exception 'Calculate a valid company route quote before accepting this delivery'; end if;
 insert into public.offers(request_id,provider_organization_id,created_by,price,details,status,delivery_route_quote_id)
 values(p_delivery_request_id,p_organization_id,v_user,v_quote.delivery_fee_egp,
  'قبول شركة التوصيل لطلب خارجي من المطعم. '||coalesce(nullif(left(trim(coalesce(p_response_notes,'')),800),''),''),
  'accepted',v_quote.id) returning id into v_offer_id;
 update public.restaurant_external_delivery_dispatch set status='accepted',offer_id=v_offer_id,
  responded_by=v_user,responded_at=now(),response_notes=nullif(left(trim(coalesce(p_response_notes,'')),1000),''),updated_at=now()
 where id=v_dispatch.id;
 update public.restaurant_external_delivery_dispatch set status='cancelled',updated_at=now()
 where delivery_request_id=p_delivery_request_id and id<>v_dispatch.id and status='pending';
 return jsonb_build_object('state','accepted','offer_id',v_offer_id,'delivery_fee_egp',v_quote.delivery_fee_egp);
end;
$function$;