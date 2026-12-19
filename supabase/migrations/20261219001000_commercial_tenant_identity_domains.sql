-- Commercial tenant identity and verified custom-domain workflow.
-- Release branch only. DNS is verified by the Edge Function, never by a client-supplied "verified" flag.

alter table public.commercial_tenant_branding
  add column if not exists trade_name text,
  add column if not exists contact_name text,
  add column if not exists contact_whatsapp text,
  add column if not exists contact_address text,
  add column if not exists website_url text;

alter table public.commercial_tenant_domains
  add column if not exists verification_method text not null default 'dns_txt'
    check (verification_method in ('dns_txt','http_file'));

create or replace function public.commercial_tenant_identity_get()
returns jsonb
language plpgsql security definer set search_path = ''
as $function$
declare v_actor uuid := auth.uid(); v_result jsonb;
begin
  if v_actor is null then raise exception 'Authentication required'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'tenant_id',t.id,'tenant_key',t.tenant_key,'display_name',t.display_name,
    'tenant_kind',t.tenant_kind,'lifecycle_status',t.lifecycle_status,
    'branding',coalesce((select to_jsonb(b) from public.commercial_tenant_branding b where b.tenant_id=t.id),'{}'::jsonb),
    'domains',coalesce((select jsonb_agg(to_jsonb(d) order by d.created_at desc)
      from public.commercial_tenant_domains d where d.tenant_id=t.id),'[]'::jsonb)
  ) order by t.created_at desc),'[]'::jsonb) into v_result
  from public.commercial_tenants t
  where exists(select 1 from public.commercial_tenant_memberships m
    where m.tenant_id=t.id and m.user_id=v_actor and m.membership_status='active'
      and m.member_role in ('tenant_owner','company_admin'));
  return jsonb_build_object('tenants',v_result);
end;
$function$;

create or replace function public.commercial_tenant_identity_save(
  p_tenant_id uuid,p_trade_name text,p_logo_url text,p_primary_color text,p_secondary_color text,
  p_contact_name text,p_support_phone text,p_contact_whatsapp text,p_support_email text,
  p_contact_address text,p_website_url text
) returns boolean
language plpgsql security definer set search_path = ''
as $function$
declare v_actor uuid := auth.uid();
begin
  if v_actor is null then raise exception 'Authentication required'; end if;
  if not exists(select 1 from public.commercial_tenant_memberships m
    join public.commercial_tenants t on t.id=m.tenant_id
    where m.tenant_id=p_tenant_id and m.user_id=v_actor and m.membership_status='active'
      and m.member_role in ('tenant_owner','company_admin')
      and t.lifecycle_status not in ('suspended','closed')) then
    raise exception 'Tenant owner or company administrator permission required';
  end if;
  if p_trade_name is null or char_length(trim(p_trade_name)) not between 2 and 120 then
    raise exception 'Trade name must contain 2 to 120 characters';
  end if;
  if p_primary_color !~ '^#[0-9A-Fa-f]{6}$' or p_secondary_color !~ '^#[0-9A-Fa-f]{6}$' then
    raise exception 'Invalid brand color';
  end if;
  if p_logo_url is not null and (length(p_logo_url)>2048 or p_logo_url !~ '^https://') then
    raise exception 'Logo must be an HTTPS URL';
  end if;
  if p_support_email is not null and p_support_email !~* '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}$' then
    raise exception 'Invalid contact email';
  end if;
  if p_website_url is not null and (length(p_website_url)>2048 or p_website_url !~ '^https://') then
    raise exception 'Website must be an HTTPS URL';
  end if;
  insert into public.commercial_tenant_branding
    (tenant_id,app_name,trade_name,logo_url,primary_color,secondary_color,
     contact_name,support_phone,contact_whatsapp,support_email,contact_address,website_url,updated_by,updated_at)
  values(p_tenant_id,trim(p_trade_name),trim(p_trade_name),nullif(trim(p_logo_url),''),p_primary_color,p_secondary_color,
    nullif(trim(p_contact_name),''),nullif(trim(p_support_phone),''),nullif(trim(p_contact_whatsapp),''),
    nullif(lower(trim(p_support_email)),''),nullif(trim(p_contact_address),''),nullif(trim(p_website_url),''),v_actor,now())
  on conflict(tenant_id) do update set app_name=excluded.app_name,trade_name=excluded.trade_name,
    logo_url=excluded.logo_url,primary_color=excluded.primary_color,secondary_color=excluded.secondary_color,
    contact_name=excluded.contact_name,support_phone=excluded.support_phone,
    contact_whatsapp=excluded.contact_whatsapp,support_email=excluded.support_email,
    contact_address=excluded.contact_address,website_url=excluded.website_url,
    updated_by=v_actor,updated_at=now();
  insert into public.commercial_tenant_audit_log(tenant_id,actor_user_id,action_code,entity_type,details)
  values(p_tenant_id,v_actor,'tenant.identity_updated','commercial_tenant_branding',
    jsonb_build_object('trade_name',trim(p_trade_name),'logo_changed',p_logo_url is not null));
  return true;
end;
$function$;

create or replace function public.commercial_tenant_domain_request(p_tenant_id uuid,p_hostname text)
returns jsonb
language plpgsql security definer set search_path = ''
as $function$
declare v_actor uuid:=auth.uid(); v_host text; v_token text; v_id uuid;
begin
  if v_actor is null then raise exception 'Authentication required'; end if;
  if not exists(select 1 from public.commercial_tenant_memberships m
    join public.commercial_tenants t on t.id=m.tenant_id
    where m.tenant_id=p_tenant_id and m.user_id=v_actor and m.membership_status='active'
      and m.member_role in ('tenant_owner','company_admin')
      and t.lifecycle_status not in ('suspended','closed')) then
    raise exception 'Tenant owner or company administrator permission required';
  end if;
  v_host:=lower(trim(p_hostname));
  if v_host is null or length(v_host)>253 or v_host !~ '^(?=.{1,253}$)([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,63}$'
     or v_host in ('localhost','example.com') then raise exception 'Invalid custom domain hostname'; end if;
  if exists(select 1 from public.commercial_tenant_domains d where d.hostname=v_host
      and d.tenant_id<>p_tenant_id and d.verification_status<>'revoked') then
    raise exception 'Domain is already registered to another tenant';
  end if;
  v_token:='maaref-domain-verification='||encode(gen_random_bytes(24),'hex');
  insert into public.commercial_tenant_domains
    (tenant_id,hostname,domain_kind,verification_status,verification_token_hash,verification_method,is_primary)
  values(p_tenant_id,v_host,'custom','pending',encode(extensions.digest(v_token,'sha256'),'hex'),'dns_txt',false)
  on conflict(hostname) do update set verification_status='pending',
    verification_token_hash=excluded.verification_token_hash,verified_at=null,is_primary=false,
    updated_at=now()
  returning id into v_id;
  insert into public.commercial_tenant_audit_log(tenant_id,actor_user_id,action_code,entity_type,entity_id,details)
  values(p_tenant_id,v_actor,'domain.verification_requested','commercial_tenant_domain',v_id::text,
    jsonb_build_object('hostname',v_host,'method','dns_txt'));
  return jsonb_build_object('domain_id',v_id,'hostname',v_host,'dns_record_type','TXT',
    'dns_record_name','_maaref-verification.'||v_host,'dns_record_value',v_token);
end;
$function$;

create or replace function public.commercial_tenant_domain_finalize_verified(p_domain_id uuid)
returns boolean
language plpgsql security definer set search_path = ''
as $function$
declare v_domain public.commercial_tenant_domains%rowtype;
begin
  if coalesce(auth.role(),'')<>'service_role' then raise exception 'Server verification only'; end if;
  select * into v_domain from public.commercial_tenant_domains where id=p_domain_id for update;
  if not found or v_domain.verification_status<>'pending' or v_domain.verification_token_hash is null then
    raise exception 'Pending domain verification not found';
  end if;
  update public.commercial_tenant_domains set verification_status='verified',verified_at=now(),
    updated_at=now() where id=p_domain_id;
  insert into public.commercial_tenant_audit_log(tenant_id,action_code,entity_type,entity_id,details)
  values(v_domain.tenant_id,'domain.dns_verified','commercial_tenant_domain',p_domain_id::text,
    jsonb_build_object('hostname',v_domain.hostname,'method','dns_txt'));
  return true;
end;
$function$;

create or replace function public.commercial_tenant_domain_set_primary(p_tenant_id uuid,p_domain_id uuid)
returns boolean
language plpgsql security definer set search_path = ''
as $function$
declare v_actor uuid:=auth.uid();
begin
  if v_actor is null or not exists(select 1 from public.commercial_tenant_memberships m
    where m.tenant_id=p_tenant_id and m.user_id=v_actor and m.membership_status='active'
      and m.member_role in ('tenant_owner','company_admin')) then
    raise exception 'Tenant owner or company administrator permission required';
  end if;
  if not exists(select 1 from public.commercial_tenant_domains d where d.id=p_domain_id
    and d.tenant_id=p_tenant_id and d.verification_status='verified') then
    raise exception 'Only a verified domain can be primary';
  end if;
  update public.commercial_tenant_domains set is_primary=(id=p_domain_id),updated_at=now()
    where tenant_id=p_tenant_id and verification_status='verified';
  insert into public.commercial_tenant_audit_log(tenant_id,actor_user_id,action_code,entity_type,entity_id)
  values(p_tenant_id,v_actor,'domain.primary_changed','commercial_tenant_domain',p_domain_id::text);
  return true;
end;
$function$;

revoke all on function public.commercial_tenant_identity_get() from public,anon;
revoke all on function public.commercial_tenant_identity_save(uuid,text,text,text,text,text,text,text,text,text,text) from public,anon;
revoke all on function public.commercial_tenant_domain_request(uuid,text) from public,anon;
revoke all on function public.commercial_tenant_domain_finalize_verified(uuid) from public,anon,authenticated;
revoke all on function public.commercial_tenant_domain_set_primary(uuid,uuid) from public,anon;
grant execute on function public.commercial_tenant_identity_get() to authenticated;
grant execute on function public.commercial_tenant_identity_save(uuid,text,text,text,text,text,text,text,text,text,text) to authenticated;
grant execute on function public.commercial_tenant_domain_request(uuid,text) to authenticated;
grant execute on function public.commercial_tenant_domain_finalize_verified(uuid) to service_role;
grant execute on function public.commercial_tenant_domain_set_primary(uuid,uuid) to authenticated;
