-- Enforce the final request-completion transition in the database.
-- Only an authorized member of the customer organization may complete
-- an in-progress request that has an accepted offer.
create or replace function public.complete_service_request(p_request_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_org_id uuid;
  v_status text;
begin
  if (select auth.uid()) is null then
    raise exception 'Sign in is required' using errcode = '42501';
  end if;

  select r.organization_id, r.status
    into v_org_id, v_status
  from public.service_requests r
  where r.id = p_request_id
  for update;

  if v_org_id is null then
    raise exception 'Request not found';
  end if;

  if not private.has_org_role(v_org_id, array['owner','admin','manager']) then
    raise exception 'Only the authorized customer team can complete this request'
      using errcode = '42501';
  end if;

  if v_status <> 'in_progress' then
    raise exception 'Only an in-progress request can be completed';
  end if;

  if not exists (
    select 1
    from public.offers o
    where o.request_id = p_request_id
      and o.status = 'accepted'
  ) then
    raise exception 'An accepted offer is required before completion';
  end if;

  update public.service_requests
  set status = 'completed',
      updated_at = now()
  where id = p_request_id
    and status = 'in_progress';
end;
$$;

revoke all on function public.complete_service_request(uuid) from public, anon;
grant execute on function public.complete_service_request(uuid) to authenticated;
