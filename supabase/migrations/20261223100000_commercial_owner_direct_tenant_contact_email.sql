-- Separate the registered Maaref owner account email from the company's public contact email.
-- Feature branch only. Replays against disposable local Supabase; never apply to production without review.

begin;

create or replace function public.commercial_owner_create_direct_tenant_for_email(
  p_display_name text,
  p_owner_email text,
  p_contact_email text,
  p_contact_phone text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner_user_id uuid;
  v_tenant_id uuid;
  v_owner_email text := lower(btrim(coalesce(p_owner_email,'')));
  v_contact_email text := nullif(lower(btrim(coalesce(p_contact_email,''))), '');
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;

  if char_length(btrim(coalesce(p_display_name,''))) not between 2 and 180
     or v_owner_email = '' or position('@' in v_owner_email) < 2 then
    raise exception 'valid company name and registered owner email are required' using errcode = '22023';
  end if;

  if v_contact_email is not null and position('@' in v_contact_email) < 2 then
    raise exception 'contact email must be valid when supplied' using errcode = '22023';
  end if;

  select u.id into v_owner_user_id
  from auth.users u
  where lower(u.email) = v_owner_email
  order by u.created_at desc
  limit 1;

  if v_owner_user_id is null then
    raise exception 'email is not registered; ask the customer to create a Maaref account first' using errcode = '22023';
  end if;

  insert into commercial.business_tenants(
    display_name, source_type, reseller_id, created_by, status,
    contact_email, contact_phone
  ) values (
    btrim(p_display_name), 'direct', null, auth.uid(), 'pending',
    v_contact_email, nullif(btrim(coalesce(p_contact_phone,'')), '')
  ) returning id into v_tenant_id;

  insert into commercial.tenant_memberships(
    tenant_id, user_id, member_role, membership_status, invited_by, activated_at
  ) values (
    v_tenant_id, v_owner_user_id, 'owner', 'active', auth.uid(), now()
  );

  return v_tenant_id;
end;
$$;

-- Backward-compatible 3-argument signature: preserve the historical behavior
-- for existing callers by using the registered account email as contact email.
create or replace function public.commercial_owner_create_direct_tenant_for_email(
  p_display_name text,
  p_owner_email text,
  p_contact_phone text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
begin
  return public.commercial_owner_create_direct_tenant_for_email(
    p_display_name,
    p_owner_email,
    p_owner_email,
    p_contact_phone
  );
end;
$$;

revoke all on function public.commercial_owner_create_direct_tenant_for_email(text,text,text,text) from public, anon, authenticated;
revoke all on function public.commercial_owner_create_direct_tenant_for_email(text,text,text) from public, anon, authenticated;
grant execute on function public.commercial_owner_create_direct_tenant_for_email(text,text,text,text) to authenticated;
grant execute on function public.commercial_owner_create_direct_tenant_for_email(text,text,text) to authenticated;

commit;
