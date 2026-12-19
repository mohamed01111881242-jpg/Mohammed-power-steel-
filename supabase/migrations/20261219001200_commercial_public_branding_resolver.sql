-- Public, minimal white-label identity resolver for verified primary custom domains.
-- Does not expose tenant IDs, membership, billing, contact details, or operational records.

create or replace function public.commercial_public_branding_by_hostname(p_hostname text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_host text;
  v_result jsonb;
begin
  v_host := lower(trim(coalesce(p_hostname,'')));
  if length(v_host) > 253
     or v_host !~ '^(?=.{1,253}$)([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?[.])+[a-z]{2,63}$' then
    return null;
  end if;

  select jsonb_build_object(
    'trade_name', coalesce(nullif(trim(b.trade_name),''), nullif(trim(b.app_name),''), t.display_name),
    'logo_url', case when b.logo_url like 'https://%' then b.logo_url else null end,
    'primary_color', case when b.primary_color ~ '^#[0-9A-Fa-f]{6}$' then b.primary_color else '#202124' end,
    'secondary_color', case when b.secondary_color ~ '^#[0-9A-Fa-f]{6}$' then b.secondary_color else '#F5B400' end,
    'website_url', case when b.website_url like 'https://%' then b.website_url else null end
  )
  into v_result
  from public.commercial_tenant_domains d
  join public.commercial_tenants t on t.id=d.tenant_id
  left join public.commercial_tenant_branding b on b.tenant_id=t.id
  where d.hostname=v_host
    and d.verification_status='verified'
    and d.is_primary=true
    and t.lifecycle_status='active'
  limit 1;

  return v_result;
end;
$function$;

revoke all on function public.commercial_public_branding_by_hostname(text) from public;
grant execute on function public.commercial_public_branding_by_hostname(text) to anon, authenticated;

comment on function public.commercial_public_branding_by_hostname(text) is
  'Returns only public white-label brand fields for an active tenant on its verified primary domain.';
