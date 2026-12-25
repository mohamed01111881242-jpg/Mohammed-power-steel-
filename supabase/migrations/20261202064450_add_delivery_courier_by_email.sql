
create or replace function public.add_delivery_courier_by_email(
  p_organization_id uuid,
  p_email text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid;
begin
  if (select auth.uid()) is null
     or not private.has_org_role(p_organization_id, array['owner','admin','manager']) then
    raise exception 'Delivery company manager access required' using errcode = '42501';
  end if;

  if not exists (
    select 1 from public.organizations
    where id = p_organization_id and account_type = 'delivery_company'
  ) then
    raise exception 'A delivery company is required';
  end if;

  if nullif(trim(p_email), '') is null then
    raise exception 'Courier email is required';
  end if;

  select u.id into v_user_id
  from auth.users u
  where lower(u.email) = lower(trim(p_email))
  limit 1;

  if v_user_id is null then
    raise exception 'No account found for this email. Ask the courier to register first from the courier portal.';
  end if;

  insert into public.memberships(organization_id, user_id, member_role)
  values (p_organization_id, v_user_id, 'staff')
  on conflict (organization_id, user_id) do nothing;

  insert into public.delivery_courier_presence(organization_id, user_id, is_available)
  values (p_organization_id, v_user_id, false)
  on conflict (organization_id, user_id) do nothing;

  return v_user_id;
end;
$$;

revoke all on function public.add_delivery_courier_by_email(uuid, text) from public, anon;
grant execute on function public.add_delivery_courier_by_email(uuid, text) to authenticated;
