-- Avoid sending both a targeted food-order alert and a generic marketplace-match alert
-- to the same selected restaurant. The targeted notification is authoritative.
create or replace function private.notify_maaref_matching_providers()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare v_user_id uuid; v_org_name text;
begin
  if new.is_public is not true or new.status <> 'open' then return new; end if;
  for v_user_id in
    select distinct m.user_id
    from public.organizations o
    join public.memberships m on m.organization_id=o.id
    where o.id <> new.organization_id
      and (new.targeted_provider_organization_id is null
        or o.id <> new.targeted_provider_organization_id)
      and m.user_id <> new.created_by
      and (
        (o.account_type='restaurant' and new.request_type='food_order')
        or (o.account_type='delivery_company' and new.request_type='delivery')
        or (o.account_type not in ('restaurant','delivery_company') and new.request_type not in ('food_order','delivery'))
      )
      and (
        (nullif(trim(coalesce(new.city,'')),'') is not null and nullif(trim(coalesce(o.city,'')),'') is not null
          and lower(trim(new.city))=lower(trim(o.city)))
        or (nullif(trim(coalesce(new.city,'')),'') is not null and exists (
          select 1 from unnest(coalesce(o.service_areas,'{}'::text[])) a
          where length(trim(a))>=2 and (
            lower(trim(new.city))=lower(trim(a))
            or lower(new.city) like '%'||lower(trim(a))||'%'
            or lower(trim(a)) like '%'||lower(trim(new.city))||'%'
          )
        ))
        or exists (
          select 1 from unnest(coalesce(o.specialties,'{}'::text[])) s
          where length(trim(s))>=2
            and (new.details ilike '%'||trim(s)||'%' or new.title ilike '%'||trim(s)||'%')
        )
      )
  loop
    perform private.queue_maaref_notification(
      v_user_id,
      'request:'||new.id::text,
      case when new.request_type='delivery' then 'delivery' else 'new_request' end,
      case when new.request_type='delivery' then 'طلب توصيل جديد مناسب لك' else 'طلب جديد مناسب لنشاطك' end,
      left(new.title||case when new.city is not null then ' · '||new.city else '' end,220),
      'provider.html#requests',
      jsonb_build_object('request_id',new.id,'request_type',new.request_type,'city',new.city)
    );
  end loop;
  return new;
end;
$$;
revoke all on function private.notify_maaref_matching_providers() from public, anon, authenticated;
