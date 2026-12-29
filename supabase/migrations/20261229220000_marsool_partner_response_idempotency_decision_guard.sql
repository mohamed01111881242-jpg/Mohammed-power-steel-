-- Tighten exact-offer idempotency: the same key cannot replay the opposite decision.
-- Bind partner response to the exact immutable compensation offer ID and version.
create or replace function public.marsool_partner_respond_compensation_offer(
  p_offer_id uuid,
  p_offer_version integer,
  p_accept boolean,
  p_idempotency_key text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_partner uuid;
  v_assistance public.marsool_partner_assistance%rowtype;
  v_offer public.marsool_partner_assistance_offers%rowtype;
  v_event public.marsool_partner_assistance_events%rowtype;
  v_status text;
  v_event_type text;
begin
  v_partner := (select auth.uid());
  if v_partner is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  if p_offer_id is null or p_offer_version is null or p_offer_version < 1
     or p_accept is null
     or char_length(trim(coalesce(p_idempotency_key,''))) not between 8 and 128 then
    raise exception 'Exact offer, version, response and idempotency key are required';
  end if;

  select * into v_event
  from public.marsool_partner_assistance_events
  where idempotency_key=trim(p_idempotency_key);
  if found then
    if v_event.actor_user_id is distinct from v_partner
       or v_event.event_type not in ('partner_accepted','partner_declined','offer_expired')
       or (v_event.event_details->>'offer_id') is distinct from p_offer_id::text
       or (v_event.event_details->>'offer_version') is distinct from p_offer_version::text
       or (v_event.event_details->>'requested_accept') is distinct from p_accept::text then
      raise exception 'Idempotency key belongs to another response or offer';
    end if;
    return jsonb_build_object(
      'assistance_id',v_event.assistance_id,
      'offer_id',p_offer_id,
      'offer_version',p_offer_version,
      'status',v_event.resulting_status,
      'replayed',true
    );
  end if;

  select * into v_offer
  from public.marsool_partner_assistance_offers
  where id=p_offer_id and offer_version=p_offer_version
  for update;
  if not found then raise exception 'Exact compensation offer version not found'; end if;
  if v_offer.partner_user_id is distinct from v_partner then
    raise exception 'Only the invited partner may respond to this offer' using errcode='42501';
  end if;

  select * into v_assistance
  from public.marsool_partner_assistance
  where id=v_offer.assistance_id
  for update;
  if not found or v_assistance.selected_partner_user_id is distinct from v_partner then
    raise exception 'Only the currently selected partner may respond' using errcode='42501';
  end if;
  if v_assistance.assistance_status<>'offered' or v_offer.offer_status<>'offered' then
    raise exception 'This exact compensation offer is no longer open';
  end if;

  if v_offer.expires_at<=now() then
    update public.marsool_partner_assistance_offers
      set offer_status='expired' where id=v_offer.id;
    update public.marsool_partner_assistance
      set assistance_status='expired' where id=v_assistance.id;
    insert into public.marsool_partner_assistance_events(
      assistance_id,request_id,actor_user_id,event_type,previous_status,resulting_status,event_details,idempotency_key
    ) values (
      v_assistance.id,v_assistance.request_id,v_partner,'offer_expired','offered','expired',
      jsonb_build_object('offer_id',v_offer.id,'offer_version',v_offer.offer_version,
        'requested_accept',p_accept),
      trim(p_idempotency_key)
    );
    return jsonb_build_object('assistance_id',v_assistance.id,'offer_id',v_offer.id,
      'offer_version',v_offer.offer_version,'status','expired','replayed',false);
  end if;

  v_status:=case when p_accept then 'accepted' else 'declined' end;
  v_event_type:=case when p_accept then 'partner_accepted' else 'partner_declined' end;

  update public.marsool_partner_assistance_offers
    set offer_status=v_status,accepted_at=case when p_accept then now() else null end
    where id=v_offer.id;
  update public.marsool_partner_assistance
    set assistance_status=v_status,
        accepted_at=case when p_accept then now() else null end,
        agreed_compensation=case when p_accept then v_offer.amount else null end,
        currency_code=case when p_accept then v_offer.currency_code else 'EGP' end,
        compensation_snapshot=case when p_accept then v_offer.terms_snapshot else null end
    where id=v_assistance.id;

  insert into public.marsool_partner_assistance_events(
    assistance_id,request_id,actor_user_id,event_type,previous_status,resulting_status,event_details,idempotency_key
  ) values (
    v_assistance.id,v_assistance.request_id,v_partner,v_event_type,'offered',v_status,
    jsonb_build_object('offer_id',v_offer.id,'offer_version',v_offer.offer_version,
      'requested_accept',p_accept,'amount',v_offer.amount,'currency_code',v_offer.currency_code),
    trim(p_idempotency_key)
  );

  if p_accept then
    insert into public.marsool_partner_assistance_events(
      assistance_id,request_id,actor_user_id,event_type,previous_status,resulting_status,event_details,idempotency_key
    ) values (
      v_assistance.id,v_assistance.request_id,v_partner,'compensation_agreed','offered','accepted',
      jsonb_build_object('offer_id',v_offer.id,'offer_version',v_offer.offer_version,
        'requested_accept',p_accept,'amount',v_offer.amount,'currency_code',v_offer.currency_code,'terms_snapshot',v_offer.terms_snapshot),
      trim(p_idempotency_key)||':compensation-agreed'
    );
  end if;

  return jsonb_build_object('assistance_id',v_assistance.id,'offer_id',v_offer.id,
    'offer_version',v_offer.offer_version,'status',v_status,
    'agreed_compensation',case when p_accept then v_offer.amount else null end,
    'currency_code',case when p_accept then v_offer.currency_code else null end,'replayed',false);
end;
$function$;

-- Backward-compatible entry point: resolves the sole current open offer, then
-- delegates to the version-bound RPC. New clients should pass offer ID/version.
create or replace function public.marsool_partner_respond_assistance(
  p_assistance_id uuid,p_accept boolean,p_idempotency_key text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_offer public.marsool_partner_assistance_offers%rowtype;
begin
  if (select auth.uid()) is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  select * into v_offer
  from public.marsool_partner_assistance_offers
  where assistance_id=p_assistance_id
    and partner_user_id=(select auth.uid())
    and offer_status='offered'
  order by offer_version desc
  limit 1;
  if not found then raise exception 'No open compensation offer for this partner'; end if;
  return public.marsool_partner_respond_compensation_offer(
    v_offer.id,v_offer.offer_version,p_accept,p_idempotency_key
  );
end;
$function$;

revoke all on function public.marsool_partner_respond_compensation_offer(uuid,integer,boolean,text) from public,anon;
grant execute on function public.marsool_partner_respond_compensation_offer(uuid,integer,boolean,text) to authenticated;
revoke all on function public.marsool_partner_respond_assistance(uuid,boolean,text) from public,anon;
grant execute on function public.marsool_partner_respond_assistance(uuid,boolean,text) to authenticated;

comment on function public.marsool_partner_respond_compensation_offer(uuid,integer,boolean,text) is
  'Accepts or declines only the exact immutable compensation offer ID and version addressed to the authenticated selected partner.';
