-- Ensure only the customer request owner can decide offers through the guarded RPC.
drop policy if exists offer_update_parties on public.offers;
revoke update on table public.offers from public, anon, authenticated;

create or replace function public.respond_to_offer(p_offer_id uuid, p_decision text)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_request_id uuid;
  v_request_org_id uuid;
  v_request_status text;
begin
  if (select auth.uid()) is null then
    raise exception 'Sign in is required' using errcode = '42501';
  end if;
  if p_decision not in ('accepted','rejected') then
    raise exception 'Invalid offer decision' using errcode = '22023';
  end if;
  select o.request_id into v_request_id
  from public.offers o where o.id = p_offer_id;
  if v_request_id is null then raise exception 'Offer not found' using errcode = 'P0002'; end if;
  select r.organization_id,r.status into v_request_org_id,v_request_status
  from public.service_requests r where r.id = v_request_id for update;
  if v_request_org_id is null then raise exception 'Request not found' using errcode = 'P0002'; end if;
  if not private.has_org_role(v_request_org_id,array['owner','admin','manager']) then
    raise exception 'Only the request owner team can decide on offers' using errcode = '42501';
  end if;
  if v_request_status <> 'open' then raise exception 'This request is no longer open' using errcode = '55000'; end if;
  update public.offers set status=p_decision,
    accepted_at=case when p_decision='accepted' then now() else null end,
    updated_at=now()
  where id=p_offer_id and status='submitted';
  if not found then raise exception 'This offer has already been processed' using errcode = '55000'; end if;
  if p_decision='accepted' then
    update public.service_requests set status='in_progress',updated_at=now()
    where id=v_request_id and status='open';
    if not found then raise exception 'The request state changed while accepting the offer' using errcode = '40001'; end if;
    update public.offers set status='rejected',updated_at=now()
    where request_id=v_request_id and id<>p_offer_id and status='submitted';
  end if;
end;
$function$;
revoke all on function public.respond_to_offer(uuid,text) from public, anon;
grant execute on function public.respond_to_offer(uuid,text) to authenticated;
