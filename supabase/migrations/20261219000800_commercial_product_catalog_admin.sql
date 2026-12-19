-- Commercial product catalog and owner administration.
-- Release-branch only. No production application or deployment in this migration.
-- Catalog entries are not operational modules; "available" requires an explicit owner release review.

create table if not exists public.commercial_product_categories (
  id uuid primary key default gen_random_uuid(),
  category_code text not null unique
    check (category_code ~ '^[a-z][a-z0-9_-]{1,47}$'),
  category_name text not null
    check (char_length(trim(category_name)) between 2 and 100),
  description text not null default ''
    check (char_length(description) <= 1000),
  is_active boolean not null default true,
  sort_order integer not null default 100 check (sort_order between 0 and 100000),
  created_by uuid references auth.users(id) on delete set null,
  updated_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.commercial_products (
  id uuid primary key default gen_random_uuid(),
  category_id uuid not null references public.commercial_product_categories(id) on delete restrict,
  product_code text not null unique
    check (product_code ~ '^[a-z][a-z0-9_-]{1,63}$'),
  product_name text not null
    check (char_length(trim(product_name)) between 2 and 120),
  short_description text not null default ''
    check (char_length(short_description) <= 500),
  description text not null default ''
    check (char_length(description) <= 10000),
  lifecycle_status text not null default 'planned'
    check (lifecycle_status in ('planned','in_development','pilot','available','paused','retired')),
  rent_enabled boolean not null default true,
  sale_enabled boolean not null default false,
  demo_available boolean not null default false,
  sort_order integer not null default 100 check (sort_order between 0 and 100000),
  release_approved_at timestamptz,
  release_approved_by uuid references auth.users(id) on delete set null,
  created_by uuid references auth.users(id) on delete set null,
  updated_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (lifecycle_status <> 'available' or
         (release_approved_at is not null and release_approved_by is not null))
);

create table if not exists public.commercial_product_features (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.commercial_products(id) on delete cascade,
  feature_code text not null
    check (feature_code ~ '^[a-z][a-z0-9_.-]{1,79}$'),
  feature_name text not null
    check (char_length(trim(feature_name)) between 2 and 120),
  description text not null default ''
    check (char_length(description) <= 1500),
  is_core boolean not null default true,
  is_active boolean not null default true,
  sort_order integer not null default 100 check (sort_order between 0 and 100000),
  created_by uuid references auth.users(id) on delete set null,
  updated_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(product_id, feature_code)
);

create table if not exists public.commercial_product_addons (
  id uuid primary key default gen_random_uuid(),
  addon_code text not null unique
    check (addon_code ~ '^[a-z][a-z0-9_-]{1,63}$'),
  addon_name text not null
    check (char_length(trim(addon_name)) between 2 and 120),
  description text not null default ''
    check (char_length(description) <= 1500),
  lifecycle_status text not null default 'planned'
    check (lifecycle_status in ('planned','in_development','pilot','available','paused','retired')),
  created_by uuid references auth.users(id) on delete set null,
  updated_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.commercial_product_addon_links (
  product_id uuid not null references public.commercial_products(id) on delete cascade,
  addon_id uuid not null references public.commercial_product_addons(id) on delete restrict,
  is_recommended boolean not null default false,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  primary key(product_id, addon_id)
);

create table if not exists public.commercial_product_release_reviews (
  id bigint generated always as identity primary key,
  product_id uuid not null references public.commercial_products(id) on delete restrict,
  approved_by uuid not null references auth.users(id) on delete restrict,
  acceptance_checks jsonb not null
    check (jsonb_typeof(acceptance_checks) = 'object'),
  review_note text not null default ''
    check (char_length(review_note) <= 2000),
  created_at timestamptz not null default now()
);

do $$
declare t text;
begin
  foreach t in array array[
    'commercial_product_categories','commercial_products',
    'commercial_product_features','commercial_product_addons',
    'commercial_product_addon_links','commercial_product_release_reviews'
  ] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end;
$$;

create or replace function public.commercial_owner_save_category(
  p_category_id uuid, p_category_code text, p_category_name text,
  p_description text, p_is_active boolean, p_sort_order integer
) returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare v_actor uuid := (select auth.uid()); v_id uuid;
begin
  if v_actor is null or not coalesce(private.is_platform_admin(),false) then
    raise exception 'Platform owner permission required';
  end if;
  if p_category_code is null or p_category_code !~ '^[a-z][a-z0-9_-]{1,47}$'
     or p_category_name is null or char_length(trim(p_category_name)) not between 2 and 100
     or coalesce(char_length(p_description),0) > 1000
     or p_sort_order is null or p_sort_order not between 0 and 100000 then
    raise exception 'Invalid category fields';
  end if;
  if p_category_id is null then
    insert into public.commercial_product_categories
      (category_code,category_name,description,is_active,sort_order,created_by,updated_by)
    values (p_category_code,trim(p_category_name),coalesce(p_description,''),coalesce(p_is_active,true),p_sort_order,v_actor,v_actor)
    returning id into v_id;
  else
    update public.commercial_product_categories
    set category_code=p_category_code, category_name=trim(p_category_name),
        description=coalesce(p_description,''), is_active=coalesce(p_is_active,true),
        sort_order=p_sort_order, updated_by=v_actor, updated_at=now()
    where id=p_category_id returning id into v_id;
    if v_id is null then raise exception 'Category not found'; end if;
  end if;
  insert into public.commercial_tenant_audit_log
    (tenant_id,actor_user_id,action_code,entity_type,entity_id,details)
  values (null,v_actor,'catalog.category_saved','commercial_product_category',v_id::text,
          jsonb_build_object('category_code',p_category_code));
  return v_id;
end;
$function$;

create or replace function public.commercial_owner_save_product(
  p_product_id uuid, p_category_id uuid, p_product_code text,
  p_product_name text, p_short_description text, p_description text,
  p_lifecycle_status text, p_rent_enabled boolean, p_sale_enabled boolean,
  p_demo_available boolean, p_sort_order integer
) returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare v_actor uuid := (select auth.uid()); v_id uuid;
begin
  if v_actor is null or not coalesce(private.is_platform_admin(),false) then
    raise exception 'Platform owner permission required';
  end if;
  if p_category_id is null or not exists (
    select 1 from public.commercial_product_categories c where c.id=p_category_id and c.is_active
  ) then raise exception 'An active product category is required'; end if;
  if p_product_code is null or p_product_code !~ '^[a-z][a-z0-9_-]{1,63}$'
     or p_product_name is null or char_length(trim(p_product_name)) not between 2 and 120
     or coalesce(char_length(p_short_description),0)>500
     or coalesce(char_length(p_description),0)>10000
     or p_lifecycle_status not in ('planned','in_development','pilot','paused','retired')
     or p_sort_order is null or p_sort_order not between 0 and 100000 then
    raise exception 'Invalid product fields; availability requires release approval';
  end if;
  if p_product_id is null then
    insert into public.commercial_products
      (category_id,product_code,product_name,short_description,description,lifecycle_status,
       rent_enabled,sale_enabled,demo_available,sort_order,created_by,updated_by)
    values (p_category_id,p_product_code,trim(p_product_name),coalesce(p_short_description,''),
       coalesce(p_description,''),p_lifecycle_status,coalesce(p_rent_enabled,true),
       coalesce(p_sale_enabled,false),coalesce(p_demo_available,false),p_sort_order,v_actor,v_actor)
    returning id into v_id;
  else
    update public.commercial_products
    set category_id=p_category_id, product_code=p_product_code, product_name=trim(p_product_name),
        short_description=coalesce(p_short_description,''), description=coalesce(p_description,''),
        lifecycle_status=p_lifecycle_status, rent_enabled=coalesce(p_rent_enabled,true),
        sale_enabled=coalesce(p_sale_enabled,false), demo_available=coalesce(p_demo_available,false),
        sort_order=p_sort_order, release_approved_at=null, release_approved_by=null,
        updated_by=v_actor, updated_at=now()
    where id=p_product_id returning id into v_id;
    if v_id is null then raise exception 'Product not found'; end if;
  end if;
  insert into public.commercial_tenant_audit_log
    (tenant_id,actor_user_id,action_code,entity_type,entity_id,details)
  values (null,v_actor,'catalog.product_saved','commercial_product',v_id::text,
          jsonb_build_object('product_code',p_product_code,'lifecycle_status',p_lifecycle_status));
  return v_id;
end;
$function$;

create or replace function public.commercial_owner_save_feature(
  p_feature_id uuid, p_product_id uuid, p_feature_code text,
  p_feature_name text, p_description text, p_is_core boolean,
  p_is_active boolean, p_sort_order integer
) returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare v_actor uuid := (select auth.uid()); v_id uuid; v_product_id uuid;
begin
  if v_actor is null or not coalesce(private.is_platform_admin(),false) then
    raise exception 'Platform owner permission required';
  end if;
  if p_product_id is null or not exists(select 1 from public.commercial_products p where p.id=p_product_id)
     or p_feature_code is null or p_feature_code !~ '^[a-z][a-z0-9_.-]{1,79}$'
     or p_feature_name is null or char_length(trim(p_feature_name)) not between 2 and 120
     or coalesce(char_length(p_description),0)>1500
     or p_sort_order is null or p_sort_order not between 0 and 100000 then
    raise exception 'Invalid product feature fields';
  end if;
  if p_feature_id is null then
    insert into public.commercial_product_features
      (product_id,feature_code,feature_name,description,is_core,is_active,sort_order,created_by,updated_by)
    values (p_product_id,p_feature_code,trim(p_feature_name),coalesce(p_description,''),
      coalesce(p_is_core,true),coalesce(p_is_active,true),p_sort_order,v_actor,v_actor)
    returning id into v_id;
  else
    update public.commercial_product_features
    set product_id=p_product_id,feature_code=p_feature_code,feature_name=trim(p_feature_name),
        description=coalesce(p_description,''),is_core=coalesce(p_is_core,true),
        is_active=coalesce(p_is_active,true),sort_order=p_sort_order,updated_by=v_actor,updated_at=now()
    where id=p_feature_id returning id into v_id;
    if v_id is null then raise exception 'Feature not found'; end if;
  end if;
  select f.product_id into v_product_id from public.commercial_product_features f where f.id=v_id;
  update public.commercial_products set lifecycle_status='in_development',
    release_approved_at=null,release_approved_by=null,updated_by=v_actor,updated_at=now()
  where id=v_product_id and lifecycle_status='available';
  insert into public.commercial_tenant_audit_log
    (tenant_id,actor_user_id,action_code,entity_type,entity_id,details)
  values (null,v_actor,'catalog.feature_saved','commercial_product_feature',v_id::text,
          jsonb_build_object('product_id',v_product_id,'feature_code',p_feature_code));
  return v_id;
end;
$function$;

create or replace function public.commercial_owner_save_addon(
  p_addon_id uuid, p_addon_code text, p_addon_name text,
  p_description text, p_lifecycle_status text
) returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare v_actor uuid := (select auth.uid()); v_id uuid;
begin
  if v_actor is null or not coalesce(private.is_platform_admin(),false) then
    raise exception 'Platform owner permission required';
  end if;
  if p_addon_code is null or p_addon_code !~ '^[a-z][a-z0-9_-]{1,63}$'
     or p_addon_name is null or char_length(trim(p_addon_name)) not between 2 and 120
     or coalesce(char_length(p_description),0)>1500
     or p_lifecycle_status not in ('planned','in_development','pilot','available','paused','retired') then
    raise exception 'Invalid add-on fields';
  end if;
  if p_addon_id is null then
    insert into public.commercial_product_addons
      (addon_code,addon_name,description,lifecycle_status,created_by,updated_by)
    values (p_addon_code,trim(p_addon_name),coalesce(p_description,''),p_lifecycle_status,v_actor,v_actor)
    returning id into v_id;
  else
    update public.commercial_product_addons
    set addon_code=p_addon_code,addon_name=trim(p_addon_name),
        description=coalesce(p_description,''),lifecycle_status=p_lifecycle_status,
        updated_by=v_actor,updated_at=now()
    where id=p_addon_id returning id into v_id;
    if v_id is null then raise exception 'Add-on not found'; end if;
  end if;
  insert into public.commercial_tenant_audit_log
    (tenant_id,actor_user_id,action_code,entity_type,entity_id,details)
  values (null,v_actor,'catalog.addon_saved','commercial_product_addon',v_id::text,
          jsonb_build_object('addon_code',p_addon_code,'lifecycle_status',p_lifecycle_status));
  return v_id;
end;
$function$;

create or replace function public.commercial_owner_link_addon(
  p_product_id uuid, p_addon_id uuid, p_is_recommended boolean, p_link boolean
) returns boolean
language plpgsql security definer set search_path = ''
as $function$
declare v_actor uuid := (select auth.uid());
begin
  if v_actor is null or not coalesce(private.is_platform_admin(),false) then
    raise exception 'Platform owner permission required';
  end if;
  if p_product_id is null or p_addon_id is null then raise exception 'Product and add-on IDs are required'; end if;
  if p_link then
    insert into public.commercial_product_addon_links(product_id,addon_id,is_recommended,created_by)
    values(p_product_id,p_addon_id,coalesce(p_is_recommended,false),v_actor)
    on conflict(product_id,addon_id) do update set is_recommended=excluded.is_recommended;
  else
    delete from public.commercial_product_addon_links
    where product_id=p_product_id and addon_id=p_addon_id;
  end if;
  update public.commercial_products set lifecycle_status='in_development',
    release_approved_at=null,release_approved_by=null,updated_by=v_actor,updated_at=now()
  where id=p_product_id and lifecycle_status='available';
  insert into public.commercial_tenant_audit_log
    (tenant_id,actor_user_id,action_code,entity_type,entity_id,details)
  values(null,v_actor,'catalog.addon_link_changed','commercial_product',p_product_id::text,
    jsonb_build_object('addon_id',p_addon_id,'linked',p_link));
  return true;
end;
$function$;

create or replace function public.commercial_owner_approve_product_release(
  p_product_id uuid, p_acceptance_checks jsonb, p_review_note text
) returns boolean
language plpgsql security definer set search_path = ''
as $function$
declare
  v_actor uuid := (select auth.uid());
  v_required text[] := array[
    'end_to_end_tests','tenant_isolation_tests','role_permission_tests',
    'server_side_validation','audit_coverage','backup_retention_review',
    'privacy_legal_review','device_notification_map_tests',
    'cancellation_collection_rules','owner_release_approval'
  ];
  v_key text;
begin
  if v_actor is null or not coalesce(private.is_platform_admin(),false) then
    raise exception 'Platform owner permission required';
  end if;
  if p_product_id is null or jsonb_typeof(p_acceptance_checks)<>'object'
     or coalesce(char_length(p_review_note),0)>2000 then
    raise exception 'Product and structured acceptance review are required';
  end if;
  foreach v_key in array v_required loop
    if p_acceptance_checks->>v_key is distinct from 'true' then
      raise exception 'Release gate not satisfied: %',v_key;
    end if;
  end loop;
  if not exists(select 1 from public.commercial_products p where p.id=p_product_id
      and p.lifecycle_status in ('pilot','in_development')) then
    raise exception 'Only a pilot or in-development product can be approved';
  end if;
  insert into public.commercial_product_release_reviews
    (product_id,approved_by,acceptance_checks,review_note)
  values(p_product_id,v_actor,p_acceptance_checks,coalesce(p_review_note,''));
  update public.commercial_products
  set lifecycle_status='available',release_approved_at=now(),
      release_approved_by=v_actor,updated_by=v_actor,updated_at=now()
  where id=p_product_id;
  insert into public.commercial_tenant_audit_log
    (tenant_id,actor_user_id,action_code,entity_type,entity_id,details)
  values(null,v_actor,'catalog.product_release_approved','commercial_product',p_product_id::text,
    jsonb_build_object('acceptance_checks',p_acceptance_checks));
  return true;
end;
$function$;

revoke all on function public.commercial_owner_save_category(uuid,text,text,text,boolean,integer) from public,anon,authenticated;
revoke all on function public.commercial_owner_save_product(uuid,uuid,text,text,text,text,text,boolean,boolean,boolean,integer) from public,anon,authenticated;
revoke all on function public.commercial_owner_save_feature(uuid,uuid,text,text,text,boolean,boolean,integer) from public,anon,authenticated;
revoke all on function public.commercial_owner_save_addon(uuid,text,text,text,text) from public,anon,authenticated;
revoke all on function public.commercial_owner_link_addon(uuid,uuid,boolean,boolean) from public,anon,authenticated;
revoke all on function public.commercial_owner_approve_product_release(uuid,jsonb,text) from public,anon,authenticated;
grant execute on function public.commercial_owner_save_category(uuid,text,text,text,boolean,integer) to authenticated;
grant execute on function public.commercial_owner_save_product(uuid,uuid,text,text,text,text,text,boolean,boolean,boolean,integer) to authenticated;
grant execute on function public.commercial_owner_save_feature(uuid,uuid,text,text,text,boolean,boolean,integer) to authenticated;
grant execute on function public.commercial_owner_save_addon(uuid,text,text,text,text) to authenticated;
grant execute on function public.commercial_owner_link_addon(uuid,uuid,boolean,boolean) to authenticated;
grant execute on function public.commercial_owner_approve_product_release(uuid,jsonb,text) to authenticated;

comment on table public.commercial_products is
  'Owner-managed commercial software catalog; available status requires a recorded release approval.';
comment on table public.commercial_product_release_reviews is
  'Append-only owner release review with required acceptance gates; not a substitute for automated test evidence.';
