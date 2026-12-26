-- PROPOSAL ONLY. Apply to a disposable PostgreSQL fixture first.
-- Atomic restaurant food order v2: parent request + authoritative item snapshots + handoff.
-- No delivery child is created here; existing restaurant-ready lifecycle owns that step.

create table if not exists private.food_order_mutation_requests (
  actor_user_id uuid not null,
  idempotency_key uuid not null,
  payload_hash bytea not null,
  food_order_request_id uuid,
  created_at timestamptz not null default now(),
  primary key (actor_user_id, idempotency_key),
  constraint food_order_mutation_payload_hash_len check (octet_length(payload_hash)=32)
);

-- The idempotency ledger is an internal implementation detail. Only the
-- SECURITY DEFINER checkout function owner may read or mutate it directly.
revoke all on table private.food_order_mutation_requests from public, anon, authenticated;

-- Commercial tenant/branch/license gate. Fail closed unless the restaurant is
-- mapped to an active tenant branch with a live product license and restaurants.max > 0.
create or replace function private.restaurant_tenant_checkout_is_entitled(p_restaurant_organization_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $entitlement$
declare
  v_has_commercial_mapping boolean;
begin
  -- A restaurant with no commercial tenant/branch mapping remains eligible
  -- for the existing marketplace checkout when delivery_orders is enabled.
  -- Any commercial mapping, including inactive/pending mappings, must pass
  -- the full tenant/license/branch/pilot checks below (fail closed).
  select
    exists (
      select 1 from commercial.tenant_organization_links tol
      where tol.organization_id=p_restaurant_organization_id
    )
    or exists (
      select 1 from commercial.tenant_branches tb
      where tb.branch_organization_id=p_restaurant_organization_id
         or tb.brand_organization_id=p_restaurant_organization_id
    )
    or exists (
      select 1 from commercial.business_tenants bt
      where bt.mapped_organization_id=p_restaurant_organization_id
    )
  into v_has_commercial_mapping;

  if not v_has_commercial_mapping then
    return true;
  end if;

  return exists (
    select 1
    from commercial.tenant_organization_links tol
    join commercial.business_tenants bt on bt.id=tol.tenant_id
    join commercial.tenant_branches tb
      on tb.tenant_id=bt.id
     and tb.brand_organization_id=tol.organization_id
     and tb.branch_organization_id=p_restaurant_organization_id
     and tb.branch_status='active'
    join commercial.tenant_licenses tl
      on tl.tenant_id=bt.id
     and tl.status in ('active','trialing','grace')
     and (tl.starts_at is null or tl.starts_at<=now())
     and (
       (tl.status in ('active','trialing') and (tl.ends_at is null or tl.ends_at>=now()))
       or (tl.status='grace' and tl.grace_ends_at is not null and tl.grace_ends_at>=now())
     )
    join commercial.products pr
      on pr.id=tl.product_id
     and pr.code in ('digital_menu','maaref_core')
     and pr.lifecycle_status in ('pilot','available')
    join commercial.license_entitlements le
      on le.license_id=tl.id
     and le.entitlement_key='restaurants.max'
     and jsonb_typeof(le.entitlement_value)='number'
     and (le.entitlement_value #>> '{}')::numeric>0
    where tol.organization_id=bt.mapped_organization_id
      and tol.organization_id=tb.brand_organization_id
      and tol.unit_type='restaurant'
      and tol.status='active'
      and bt.status='active'
      and private.commercial_scope_access_allowed(
        'tenant',bt.id,'tenant.restaurant_checkout_pilot'
      )
      and (
        (bt.source_type='direct' and bt.reseller_id is null and tl.reseller_id is null)
        or
        (bt.source_type='reseller' and bt.reseller_id is not null
         and tl.reseller_id=bt.reseller_id
         and exists (
           select 1 from commercial.resellers rs
           where rs.id=bt.reseller_id and rs.status='active'
             and (rs.contract_starts_at is null or rs.contract_starts_at<=now())
             and (rs.contract_ends_at is null or rs.contract_ends_at>=now())
         )
         and exists (
           select 1 from commercial.reseller_product_grants rpg
           where rpg.reseller_id=bt.reseller_id and rpg.product_id=pr.id
             and rpg.revoked_at is null
             and rpg.valid_from<=now()
             and (rpg.valid_until is null or rpg.valid_until>=now())
         ))
      )
  );
end;
$entitlement$;

revoke all on function private.restaurant_tenant_checkout_is_entitled(uuid) from public,anon,authenticated;

create or replace function public.create_food_order_atomic_v2(
  p_idempotency_key uuid,
  p_customer_organization_id uuid,
  p_restaurant_organization_id uuid,
  p_contact_name text,
  p_contact_phone text,
  p_dropoff_address text,
  p_dropoff_latitude double precision,
  p_dropoff_longitude double precision,
  p_dropoff_city text,
  p_items jsonb,
  p_order_note text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := (select auth.uid());
  v_payload jsonb;
  v_payload_hash bytea;
  v_existing_hash bytea;
  v_existing_request uuid;
  v_request_id uuid := pg_catalog.gen_random_uuid();
  v_restaurant public.organizations%rowtype;
  v_customer public.organizations%rowtype;
  v_item jsonb;
  v_menu public.restaurant_menu_items%rowtype;
  v_item_id uuid;
  v_quantity integer;
  v_variant_name text;
  v_unit_price numeric(12,2);
  v_extras numeric(12,2);
  v_line_total numeric(12,2);
  v_selected_addons jsonb;
  v_addon_name text;
  v_addon_price numeric(12,2);
  v_addon_snapshot jsonb;
  v_details text := '';
  v_total numeric(12,2) := 0;
  v_item_count integer := 0;
  v_bad_count integer;
  v_match_count integer;
  v_order_lines jsonb := '[]'::jsonb;
  v_line jsonb;
begin
  if v_actor is null then
    raise exception 'Sign in is required' using errcode='42501';
  end if;
  if p_idempotency_key is null then
    raise exception 'An idempotency key is required' using errcode='22023';
  end if;
  if p_customer_organization_id is null or p_restaurant_organization_id is null then
    raise exception 'Customer and restaurant are required' using errcode='22023';
  end if;
  if p_items is null or jsonb_typeof(p_items)<>'array'
     or jsonb_array_length(p_items)<1 or jsonb_array_length(p_items)>30 then
    raise exception 'The cart must contain between 1 and 30 items' using errcode='22023';
  end if;
  if nullif(btrim(p_contact_name),'') is null
     or length(btrim(p_contact_name)) not between 2 and 120
     or length(regexp_replace(coalesce(p_contact_phone,''),'[^0-9]','','g')) not between 8 and 15
     or nullif(btrim(p_dropoff_address),'') is null
     or length(btrim(p_dropoff_address)) not between 5 and 500
     or nullif(btrim(p_dropoff_city),'') is null
     or p_dropoff_latitude is null or p_dropoff_latitude not between -90 and 90
     or p_dropoff_longitude is null or p_dropoff_longitude not between -180 and 180 then
    raise exception 'Complete and valid contact and delivery details are required' using errcode='22023';
  end if;
  if length(coalesce(p_order_note,''))>1000 then
    raise exception 'Order note is too long' using errcode='22023';
  end if;

  -- Hash all business inputs. JSONB canonicalizes object-key ordering.
  v_payload := jsonb_build_object(
    'customer_organization_id',p_customer_organization_id,
    'restaurant_organization_id',p_restaurant_organization_id,
    'contact_name',btrim(p_contact_name),
    'contact_phone',btrim(p_contact_phone),
    'dropoff_address',btrim(p_dropoff_address),
    'dropoff_latitude',p_dropoff_latitude,
    'dropoff_longitude',p_dropoff_longitude,
    'dropoff_city',btrim(p_dropoff_city),
    'items',p_items,
    'order_note',coalesce(p_order_note,'')
  );
  v_payload_hash := extensions.digest(convert_to(v_payload::text,'UTF8'),'sha256');

  insert into private.food_order_mutation_requests(actor_user_id,idempotency_key,payload_hash)
  values(v_actor,p_idempotency_key,v_payload_hash)
  on conflict(actor_user_id,idempotency_key) do nothing;

  select payload_hash,food_order_request_id
    into v_existing_hash,v_existing_request
  from private.food_order_mutation_requests
  where actor_user_id=v_actor and idempotency_key=p_idempotency_key
  for update;

  if v_existing_hash is distinct from v_payload_hash then
    raise exception 'Idempotency key was already used with a different order payload' using errcode='22023';
  end if;
  if v_existing_request is not null then
    return v_existing_request;
  end if;

  -- Existing committed retries remain resolvable even if ordering is later paused.
  if not public.platform_feature_is_enabled('delivery_orders') then
    raise exception 'Restaurant ordering is temporarily unavailable' using errcode='55000';
  end if;

  -- Authorization is evaluated after an existing committed retry is resolved.
  select * into v_customer
  from public.organizations
  where id=p_customer_organization_id and account_type='customer'
  for share;
  if v_customer.id is null or not private.is_org_member(p_customer_organization_id)
     or not exists(select 1 from public.memberships m where m.organization_id=p_customer_organization_id and m.user_id=v_actor) then
    raise exception 'Customer organization membership is required' using errcode='42501';
  end if;

  select * into v_restaurant
  from public.organizations
  where id=p_restaurant_organization_id
    and account_type='restaurant'
    and is_listed=true
  for share;
  if v_restaurant.id is null then
    raise exception 'The selected restaurant is unavailable' using errcode='22023';
  end if;

  if not private.restaurant_tenant_checkout_is_entitled(p_restaurant_organization_id) then
    raise exception 'Restaurant commercial entitlement is missing, inactive, or expired' using errcode='42501';
  end if;

  for v_item in select value from jsonb_array_elements(p_items)
  loop
    v_item_count := v_item_count+1;
    if jsonb_typeof(v_item)<>'object'
       or coalesce(v_item->>'menu_item_id','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       or coalesce(v_item->>'quantity','') !~ '^[0-9]{1,2}$' then
      raise exception 'Each cart line needs a valid menu item and quantity' using errcode='22023';
    end if;
    v_item_id := (v_item->>'menu_item_id')::uuid;
    v_quantity := (v_item->>'quantity')::integer;
    if v_quantity not between 1 and 50 then
      raise exception 'Item quantity must be between 1 and 50' using errcode='22023';
    end if;

    select * into v_menu
    from public.restaurant_menu_items
    where id=v_item_id
      and organization_id=p_restaurant_organization_id
      and is_available=true
    for share;
    if v_menu.id is null then
      raise exception 'A cart item is unavailable or does not belong to this restaurant' using errcode='22023';
    end if;

    if jsonb_typeof(v_menu.price_options)<>'array' or jsonb_typeof(v_menu.addons)<>'array' then
      raise exception 'Restaurant catalog data is invalid; contact support' using errcode='22023';
    end if;

    if jsonb_array_length(v_menu.price_options)>0 then
      v_variant_name := nullif(btrim(v_item->>'variant_name'),'');
      if v_variant_name is null then
        raise exception 'Choose a size or price option for %',v_menu.name using errcode='22023';
      end if;
      -- Count every matching name, but cast only values that pass the numeric format check.
      -- This avoids planner-dependent unsafe casts and rejects duplicate catalog names.
      select count(*),
        min(case when coalesce(opt->>'price','') ~ '^[0-9]+([.][0-9]{1,2})?        raise exception 'Selected price option is invalid for %',v_menu.name using errcode='22023';
      end if;
    else
      v_variant_name := coalesce(nullif(btrim(v_item->>'variant_name'),''),'السعر الأساسي');
      if v_variant_name<>'السعر الأساسي' then
        raise exception 'This item has no selectable price options' using errcode='22023';
      end if;
      v_unit_price := v_menu.price_egp;
    end if;
    if v_unit_price is null or v_unit_price<0 then
      raise exception 'The catalog price is invalid for %',v_menu.name using errcode='22023';
    end if;

    v_selected_addons := coalesce(v_item->'addons','[]'::jsonb);
    if jsonb_typeof(v_selected_addons)<>'array' or jsonb_array_length(v_selected_addons)>20 then
      raise exception 'Selected add-ons must be an array of at most 20 entries' using errcode='22023';
    end if;
    select count(*)-count(distinct value) into v_bad_count
    from jsonb_array_elements_text(v_selected_addons) as a(value);
    if coalesce(v_bad_count,0)>0 then
      raise exception 'Duplicate add-ons are not allowed' using errcode='22023';
    end if;

    v_extras := 0;
    v_addon_snapshot := '[]'::jsonb;
    for v_addon_name in select value from jsonb_array_elements_text(v_selected_addons)
    loop
      -- As above, never cast malformed catalog JSON and never accept duplicate names.
      select count(*),
        min(case when coalesce(a->>'price','') ~ '^[0-9]+([.][0-9]{1,2})?      if v_match_count<>1 or v_addon_price is null or v_addon_price<0 then
        raise exception 'An add-on is invalid for %',v_menu.name using errcode='22023';
      end if;
      v_extras := v_extras+v_addon_price;
      v_addon_snapshot := v_addon_snapshot||jsonb_build_array(jsonb_build_object('name',v_addon_name,'price',v_addon_price));
    end loop;

    v_line_total := round((v_unit_price+v_extras)*v_quantity,2);
    v_total := v_total+v_line_total;
    v_details := v_details||format(E'\n%s) %s — %s × %s — إضافات: %s — الإجمالي: %s جنيه',
      v_item_count,v_menu.name,v_variant_name,v_quantity,
      case when jsonb_array_length(v_addon_snapshot)=0 then 'بدون' else v_addon_snapshot::text end,
      v_line_total);
    v_order_lines := v_order_lines||jsonb_build_array(jsonb_build_object(
      'menu_item_id',v_menu.id,'item_name',v_menu.name,'variant_name',v_variant_name,
      'quantity',v_quantity,'unit_price_egp',v_unit_price,'addons',v_addon_snapshot,
      'extras_total_egp',v_extras,'line_total_egp',v_line_total
    ));
  end loop;

  if v_total<=0 or v_total>1000000 then
    raise exception 'Order total is outside the allowed range' using errcode='22023';
  end if;

  insert into public.service_requests(
    id,organization_id,created_by,request_type,targeted_provider_organization_id,
    title,details,city,budget_max,status,is_public
  ) values(
    v_request_id,p_customer_organization_id,v_actor,'food_order',p_restaurant_organization_id,
    'طلب وجبة من '||v_restaurant.name,
    'أصناف الطلب:'||v_details||E'\nإجمالي الطعام والإضافات: '||v_total||' جنيه'
      ||case when nullif(btrim(coalesce(p_order_note,'')),'') is null then '' else E'\nملاحظات العميل: '||left(btrim(p_order_note),1000) end,
    btrim(p_dropoff_city),v_total,'open',true
  );

  -- Parent row must exist before child item rows because of the live FK.
  for v_line in select value from jsonb_array_elements(v_order_lines)
  loop
    insert into public.restaurant_order_items(
      request_id,restaurant_organization_id,menu_item_id,item_name,variant_name,
      quantity,unit_price_egp,addons,extras_total_egp,line_total_egp
    ) values(
      v_request_id,p_restaurant_organization_id,(v_line->>'menu_item_id')::uuid,
      v_line->>'item_name',v_line->>'variant_name',(v_line->>'quantity')::integer,
      (v_line->>'unit_price_egp')::numeric,v_line->'addons',
      (v_line->>'extras_total_egp')::numeric,(v_line->>'line_total_egp')::numeric
    );
  end loop;

  insert into public.delivery_handoff_details(
    request_id,contact_name,contact_phone,dropoff_address,
    dropoff_latitude,dropoff_longitude,dropoff_city,updated_at
  ) values(
    v_request_id,btrim(p_contact_name),btrim(p_contact_phone),btrim(p_dropoff_address),
    p_dropoff_latitude,p_dropoff_longitude,btrim(p_dropoff_city),now()
  );

  update private.food_order_mutation_requests
  set food_order_request_id=v_request_id
  where actor_user_id=v_actor and idempotency_key=p_idempotency_key;

  return v_request_id;
end;
$function$;

revoke all on function public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) from public;
revoke all on function public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) from anon;
grant execute on function public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) to authenticated;

          then (opt->>'price')::numeric(12,2) else null end)
        into v_match_count,v_unit_price
      from jsonb_array_elements(v_menu.price_options) opt
      where opt->>'name'=v_variant_name
        and coalesce(opt->>'name','')<>'';
      if v_match_count<>1 or v_unit_price is null or v_unit_price<0 then
        raise exception 'Selected price option is invalid for %',v_menu.name using errcode='22023';
      end if;
    else
      v_variant_name := coalesce(nullif(btrim(v_item->>'variant_name'),''),'السعر الأساسي');
      if v_variant_name<>'السعر الأساسي' then
        raise exception 'This item has no selectable price options' using errcode='22023';
      end if;
      v_unit_price := v_menu.price_egp;
    end if;

    v_selected_addons := coalesce(v_item->'addons','[]'::jsonb);
    if jsonb_typeof(v_selected_addons)<>'array' or jsonb_array_length(v_selected_addons)>20 then
      raise exception 'Selected add-ons must be an array of at most 20 entries' using errcode='22023';
    end if;
    select count(*)-count(distinct value) into v_bad_count
    from jsonb_array_elements_text(v_selected_addons) as a(value);
    if coalesce(v_bad_count,0)>0 then
      raise exception 'Duplicate add-ons are not allowed' using errcode='22023';
    end if;

    v_extras := 0;
    v_addon_snapshot := '[]'::jsonb;
    for v_addon_name in select value from jsonb_array_elements_text(v_selected_addons)
    loop
      select count(*),min((a->>'price')::numeric(12,2))
        into v_match_count,v_addon_price
      from jsonb_array_elements(v_menu.addons) a
      where a->>'name'=v_addon_name
        and coalesce(a->>'name','')<>''
        and coalesce(a->>'price','') ~ '^[0-9]+([.][0-9]{1,2})?$';
      if v_match_count<>1 or v_addon_price is null or v_addon_price<0 then
        raise exception 'An add-on is invalid for %',v_menu.name using errcode='22023';
      end if;
      v_extras := v_extras+v_addon_price;
      v_addon_snapshot := v_addon_snapshot||jsonb_build_array(jsonb_build_object('name',v_addon_name,'price',v_addon_price));
    end loop;

    v_line_total := round((v_unit_price+v_extras)*v_quantity,2);
    v_total := v_total+v_line_total;
    v_details := v_details||format(E'\n%s) %s — %s × %s — إضافات: %s — الإجمالي: %s جنيه',
      v_item_count,v_menu.name,v_variant_name,v_quantity,
      case when jsonb_array_length(v_addon_snapshot)=0 then 'بدون' else v_addon_snapshot::text end,
      v_line_total);
    v_order_lines := v_order_lines||jsonb_build_array(jsonb_build_object(
      'menu_item_id',v_menu.id,'item_name',v_menu.name,'variant_name',v_variant_name,
      'quantity',v_quantity,'unit_price_egp',v_unit_price,'addons',v_addon_snapshot,
      'extras_total_egp',v_extras,'line_total_egp',v_line_total
    ));
  end loop;

  if v_total<=0 or v_total>1000000 then
    raise exception 'Order total is outside the allowed range' using errcode='22023';
  end if;

  insert into public.service_requests(
    id,organization_id,created_by,request_type,targeted_provider_organization_id,
    title,details,city,budget_max,status,is_public
  ) values(
    v_request_id,p_customer_organization_id,v_actor,'food_order',p_restaurant_organization_id,
    'طلب وجبة من '||v_restaurant.name,
    'أصناف الطلب:'||v_details||E'\nإجمالي الطعام والإضافات: '||v_total||' جنيه'
      ||case when nullif(btrim(coalesce(p_order_note,'')),'') is null then '' else E'\nملاحظات العميل: '||left(btrim(p_order_note),1000) end,
    btrim(p_dropoff_city),v_total,'open',true
  );

  -- Parent row must exist before child item rows because of the live FK.
  for v_line in select value from jsonb_array_elements(v_order_lines)
  loop
    insert into public.restaurant_order_items(
      request_id,restaurant_organization_id,menu_item_id,item_name,variant_name,
      quantity,unit_price_egp,addons,extras_total_egp,line_total_egp
    ) values(
      v_request_id,p_restaurant_organization_id,(v_line->>'menu_item_id')::uuid,
      v_line->>'item_name',v_line->>'variant_name',(v_line->>'quantity')::integer,
      (v_line->>'unit_price_egp')::numeric,v_line->'addons',
      (v_line->>'extras_total_egp')::numeric,(v_line->>'line_total_egp')::numeric
    );
  end loop;

  insert into public.delivery_handoff_details(
    request_id,contact_name,contact_phone,dropoff_address,
    dropoff_latitude,dropoff_longitude,dropoff_city,updated_at
  ) values(
    v_request_id,btrim(p_contact_name),btrim(p_contact_phone),btrim(p_dropoff_address),
    p_dropoff_latitude,p_dropoff_longitude,btrim(p_dropoff_city),now()
  );

  update private.food_order_mutation_requests
  set food_order_request_id=v_request_id
  where actor_user_id=v_actor and idempotency_key=p_idempotency_key;

  return v_request_id;
end;
$function$;

revoke all on function public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) from public;
revoke all on function public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) from anon;
grant execute on function public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) to authenticated;

          then (a->>'price')::numeric(12,2) else null end)
        into v_match_count,v_addon_price
      from jsonb_array_elements(v_menu.addons) a
      where a->>'name'=v_addon_name
        and coalesce(a->>'name','')<>'';
      if v_match_count<>1 or v_addon_price is null or v_addon_price<0 then
        raise exception 'An add-on is invalid for %',v_menu.name using errcode='22023';
      end if;
      v_extras := v_extras+v_addon_price;
      v_addon_snapshot := v_addon_snapshot||jsonb_build_array(jsonb_build_object('name',v_addon_name,'price',v_addon_price));
    end loop;

    v_line_total := round((v_unit_price+v_extras)*v_quantity,2);
    v_total := v_total+v_line_total;
    v_details := v_details||format(E'\n%s) %s — %s × %s — إضافات: %s — الإجمالي: %s جنيه',
      v_item_count,v_menu.name,v_variant_name,v_quantity,
      case when jsonb_array_length(v_addon_snapshot)=0 then 'بدون' else v_addon_snapshot::text end,
      v_line_total);
    v_order_lines := v_order_lines||jsonb_build_array(jsonb_build_object(
      'menu_item_id',v_menu.id,'item_name',v_menu.name,'variant_name',v_variant_name,
      'quantity',v_quantity,'unit_price_egp',v_unit_price,'addons',v_addon_snapshot,
      'extras_total_egp',v_extras,'line_total_egp',v_line_total
    ));
  end loop;

  if v_total<=0 or v_total>1000000 then
    raise exception 'Order total is outside the allowed range' using errcode='22023';
  end if;

  insert into public.service_requests(
    id,organization_id,created_by,request_type,targeted_provider_organization_id,
    title,details,city,budget_max,status,is_public
  ) values(
    v_request_id,p_customer_organization_id,v_actor,'food_order',p_restaurant_organization_id,
    'طلب وجبة من '||v_restaurant.name,
    'أصناف الطلب:'||v_details||E'\nإجمالي الطعام والإضافات: '||v_total||' جنيه'
      ||case when nullif(btrim(coalesce(p_order_note,'')),'') is null then '' else E'\nملاحظات العميل: '||left(btrim(p_order_note),1000) end,
    btrim(p_dropoff_city),v_total,'open',true
  );

  -- Parent row must exist before child item rows because of the live FK.
  for v_line in select value from jsonb_array_elements(v_order_lines)
  loop
    insert into public.restaurant_order_items(
      request_id,restaurant_organization_id,menu_item_id,item_name,variant_name,
      quantity,unit_price_egp,addons,extras_total_egp,line_total_egp
    ) values(
      v_request_id,p_restaurant_organization_id,(v_line->>'menu_item_id')::uuid,
      v_line->>'item_name',v_line->>'variant_name',(v_line->>'quantity')::integer,
      (v_line->>'unit_price_egp')::numeric,v_line->'addons',
      (v_line->>'extras_total_egp')::numeric,(v_line->>'line_total_egp')::numeric
    );
  end loop;

  insert into public.delivery_handoff_details(
    request_id,contact_name,contact_phone,dropoff_address,
    dropoff_latitude,dropoff_longitude,dropoff_city,updated_at
  ) values(
    v_request_id,btrim(p_contact_name),btrim(p_contact_phone),btrim(p_dropoff_address),
    p_dropoff_latitude,p_dropoff_longitude,btrim(p_dropoff_city),now()
  );

  update private.food_order_mutation_requests
  set food_order_request_id=v_request_id
  where actor_user_id=v_actor and idempotency_key=p_idempotency_key;

  return v_request_id;
end;
$function$;

revoke all on function public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) from public;
revoke all on function public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) from anon;
grant execute on function public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) to authenticated;

          then (opt->>'price')::numeric(12,2) else null end)
        into v_match_count,v_unit_price
      from jsonb_array_elements(v_menu.price_options) opt
      where opt->>'name'=v_variant_name
        and coalesce(opt->>'name','')<>'';
      if v_match_count<>1 or v_unit_price is null or v_unit_price<0 then
        raise exception 'Selected price option is invalid for %',v_menu.name using errcode='22023';
      end if;
    else
      v_variant_name := coalesce(nullif(btrim(v_item->>'variant_name'),''),'السعر الأساسي');
      if v_variant_name<>'السعر الأساسي' then
        raise exception 'This item has no selectable price options' using errcode='22023';
      end if;
      v_unit_price := v_menu.price_egp;
    end if;

    v_selected_addons := coalesce(v_item->'addons','[]'::jsonb);
    if jsonb_typeof(v_selected_addons)<>'array' or jsonb_array_length(v_selected_addons)>20 then
      raise exception 'Selected add-ons must be an array of at most 20 entries' using errcode='22023';
    end if;
    select count(*)-count(distinct value) into v_bad_count
    from jsonb_array_elements_text(v_selected_addons) as a(value);
    if coalesce(v_bad_count,0)>0 then
      raise exception 'Duplicate add-ons are not allowed' using errcode='22023';
    end if;

    v_extras := 0;
    v_addon_snapshot := '[]'::jsonb;
    for v_addon_name in select value from jsonb_array_elements_text(v_selected_addons)
    loop
      select count(*),min((a->>'price')::numeric(12,2))
        into v_match_count,v_addon_price
      from jsonb_array_elements(v_menu.addons) a
      where a->>'name'=v_addon_name
        and coalesce(a->>'name','')<>''
        and coalesce(a->>'price','') ~ '^[0-9]+([.][0-9]{1,2})?$';
      if v_match_count<>1 or v_addon_price is null or v_addon_price<0 then
        raise exception 'An add-on is invalid for %',v_menu.name using errcode='22023';
      end if;
      v_extras := v_extras+v_addon_price;
      v_addon_snapshot := v_addon_snapshot||jsonb_build_array(jsonb_build_object('name',v_addon_name,'price',v_addon_price));
    end loop;

    v_line_total := round((v_unit_price+v_extras)*v_quantity,2);
    v_total := v_total+v_line_total;
    v_details := v_details||format(E'\n%s) %s — %s × %s — إضافات: %s — الإجمالي: %s جنيه',
      v_item_count,v_menu.name,v_variant_name,v_quantity,
      case when jsonb_array_length(v_addon_snapshot)=0 then 'بدون' else v_addon_snapshot::text end,
      v_line_total);
    v_order_lines := v_order_lines||jsonb_build_array(jsonb_build_object(
      'menu_item_id',v_menu.id,'item_name',v_menu.name,'variant_name',v_variant_name,
      'quantity',v_quantity,'unit_price_egp',v_unit_price,'addons',v_addon_snapshot,
      'extras_total_egp',v_extras,'line_total_egp',v_line_total
    ));
  end loop;

  if v_total<=0 or v_total>1000000 then
    raise exception 'Order total is outside the allowed range' using errcode='22023';
  end if;

  insert into public.service_requests(
    id,organization_id,created_by,request_type,targeted_provider_organization_id,
    title,details,city,budget_max,status,is_public
  ) values(
    v_request_id,p_customer_organization_id,v_actor,'food_order',p_restaurant_organization_id,
    'طلب وجبة من '||v_restaurant.name,
    'أصناف الطلب:'||v_details||E'\nإجمالي الطعام والإضافات: '||v_total||' جنيه'
      ||case when nullif(btrim(coalesce(p_order_note,'')),'') is null then '' else E'\nملاحظات العميل: '||left(btrim(p_order_note),1000) end,
    btrim(p_dropoff_city),v_total,'open',true
  );

  -- Parent row must exist before child item rows because of the live FK.
  for v_line in select value from jsonb_array_elements(v_order_lines)
  loop
    insert into public.restaurant_order_items(
      request_id,restaurant_organization_id,menu_item_id,item_name,variant_name,
      quantity,unit_price_egp,addons,extras_total_egp,line_total_egp
    ) values(
      v_request_id,p_restaurant_organization_id,(v_line->>'menu_item_id')::uuid,
      v_line->>'item_name',v_line->>'variant_name',(v_line->>'quantity')::integer,
      (v_line->>'unit_price_egp')::numeric,v_line->'addons',
      (v_line->>'extras_total_egp')::numeric,(v_line->>'line_total_egp')::numeric
    );
  end loop;

  insert into public.delivery_handoff_details(
    request_id,contact_name,contact_phone,dropoff_address,
    dropoff_latitude,dropoff_longitude,dropoff_city,updated_at
  ) values(
    v_request_id,btrim(p_contact_name),btrim(p_contact_phone),btrim(p_dropoff_address),
    p_dropoff_latitude,p_dropoff_longitude,btrim(p_dropoff_city),now()
  );

  update private.food_order_mutation_requests
  set food_order_request_id=v_request_id
  where actor_user_id=v_actor and idempotency_key=p_idempotency_key;

  return v_request_id;
end;
$function$;

revoke all on function public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) from public;
revoke all on function public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) from anon;
grant execute on function public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text) to authenticated;
