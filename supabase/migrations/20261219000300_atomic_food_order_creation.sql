-- Atomic restaurant food-order creation.
-- Revalidates menu pricing/options on the server and persists request, item snapshots,
-- handoff details, linked delivery trigger effects, and notifications in one transaction.

create table if not exists public.food_order_submission_keys (
  submission_key uuid primary key,
  created_by uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null unique references public.service_requests(id) on delete cascade,
  created_at timestamptz not null default now()
);
alter table public.food_order_submission_keys enable row level security;
revoke all on public.food_order_submission_keys from anon,authenticated;
drop policy if exists food_order_submission_keys_no_direct_access on public.food_order_submission_keys;
create policy food_order_submission_keys_no_direct_access on public.food_order_submission_keys
  for all to authenticated using (false) with check (false);

create or replace function public.create_food_order_atomic(
  p_submission_key uuid,
  p_customer_organization_id uuid,
  p_restaurant_organization_id uuid,
  p_details text,
  p_city text,
  p_items jsonb,
  p_contact_name text,
  p_contact_phone text,
  p_dropoff_address text,
  p_dropoff_latitude double precision,
  p_dropoff_longitude double precision,
  p_dropoff_city text
) returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_existing_request_id uuid;
  v_request_id uuid;
  v_item jsonb;
  v_selected_addon jsonb;
  v_catalog_addon jsonb;
  v_menu public.restaurant_menu_items%rowtype;
  v_variant jsonb;
  v_menu_item_id uuid;
  v_variant_name text;
  v_quantity integer;
  v_unit_price numeric(12,2);
  v_extras_total numeric(12,2);
  v_line_total numeric(12,2);
  v_addon_name text;
  v_addon_price numeric(12,2);
  v_addons_snapshot jsonb;
  v_seen_addons text[];
  v_item_count integer := 0;
  v_details text;
begin
  if v_user_id is null then
    raise exception 'Sign in is required' using errcode='42501';
  end if;
  if p_submission_key is null then
    raise exception 'A submission key is required';
  end if;

  -- Serialize retries using the same client key so a lost network response
  -- cannot create a second food order.
  perform pg_advisory_xact_lock(hashtextextended(p_submission_key::text,0));
  select k.request_id into v_existing_request_id
  from public.food_order_submission_keys k
  where k.submission_key=p_submission_key;
  if found then
    if not exists (
      select 1 from public.food_order_submission_keys k
      where k.submission_key=p_submission_key and k.created_by=v_user_id
    ) then
      raise exception 'Submission key belongs to another account' using errcode='42501';
    end if;
    return v_existing_request_id;
  end if;

  if p_customer_organization_id is null
     or not private.is_org_member(p_customer_organization_id)
     or not exists (
       select 1 from public.organizations o
       where o.id=p_customer_organization_id and o.account_type='customer'
     ) then
    raise exception 'Customer organization access required' using errcode='42501';
  end if;
  if not public.platform_feature_is_enabled('delivery_orders') then
    raise exception 'Food ordering is currently unavailable';
  end if;
  if p_restaurant_organization_id is null
     or not exists (
       select 1 from public.organizations o
       where o.id=p_restaurant_organization_id
         and o.account_type='restaurant'
         and o.is_listed=true
     ) then
    raise exception 'Selected restaurant is not available';
  end if;
  if jsonb_typeof(p_items) is distinct from 'array' then
    raise exception 'Menu lines must be an array';
  end if;
  if jsonb_array_length(p_items) not between 1 and 50 then
    raise exception 'Add between 1 and 50 menu lines';
  end if;
  if nullif(trim(coalesce(p_city,'')),'') is null
     or char_length(trim(p_city))>120
     or char_length(coalesce(p_details,''))>4000 then
    raise exception 'Complete the city and keep order notes under 4000 characters';
  end if;
  if char_length(trim(coalesce(p_contact_name,''))) not between 2 and 120
     or length(regexp_replace(coalesce(p_contact_phone,''),'[^0-9]','','g')) not between 8 and 15
     or char_length(trim(coalesce(p_dropoff_address,''))) not between 5 and 500
     or nullif(trim(coalesce(p_dropoff_city,'')),'') is null
     or char_length(trim(p_dropoff_city))>120
     or p_dropoff_latitude is null or p_dropoff_latitude not between -90 and 90
     or p_dropoff_longitude is null or p_dropoff_longitude not between -180 and 180 then
    raise exception 'Complete recipient, phone, delivery address, city and valid map location';
  end if;

  v_details:=left(
    coalesce(nullif(trim(p_details),''),'طلب طعام من قائمة المطعم'),
    4000
  );
  insert into public.service_requests(
    organization_id,created_by,request_type,targeted_provider_organization_id,
    title,details,city,budget_min,budget_max,status,is_public,delivery_priority
  ) values (
    p_customer_organization_id,v_user_id,'food_order',p_restaurant_organization_id,
    'طلب وجبة',v_details,trim(p_city),null,null,'open',true,'standard'
  ) returning id into v_request_id;

  insert into public.food_order_submission_keys(submission_key,created_by,request_id)
  values(p_submission_key,v_user_id,v_request_id);

  for v_item in select value from jsonb_array_elements(p_items)
  loop
    v_item_count:=v_item_count+1;
    if jsonb_typeof(v_item) is distinct from 'object'
       or coalesce(v_item->>'menu_item_id','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       or coalesce(v_item->>'quantity','') !~ '^[0-9]{1,2}$' then
      raise exception 'Invalid menu item or quantity at line %',v_item_count;
    end if;
    v_menu_item_id:=(v_item->>'menu_item_id')::uuid;
    v_quantity:=(v_item->>'quantity')::integer;
    if v_quantity not between 1 and 50 then
      raise exception 'Quantity must be between 1 and 50';
    end if;

    select m.* into v_menu
    from public.restaurant_menu_items m
    where m.id=v_menu_item_id
      and m.organization_id=p_restaurant_organization_id
      and m.is_available=true
    for share;
    if not found then
      raise exception 'A selected menu item is no longer available in this restaurant';
    end if;

    v_variant_name:=coalesce(nullif(trim(v_item->>'variant_name'),''),'السعر الأساسي');
    if char_length(v_variant_name)>120 then
      raise exception 'Selected meal option name is too long';
    end if;
    if jsonb_array_length(coalesce(v_menu.price_options,'[]'::jsonb))>0 then
      select option_row.value into v_variant
      from jsonb_array_elements(v_menu.price_options) option_row(value)
      where trim(coalesce(option_row.value->>'name',''))=v_variant_name
      limit 1;
      if not found then
        raise exception 'Selected size or meal option is no longer available for %',v_menu.name;
      end if;
      if coalesce(v_variant->>'price','') !~ '^[0-9]+([.][0-9]{1,2})?$' then
        raise exception 'Restaurant menu option has an invalid price';
      end if;
      v_unit_price:=(v_variant->>'price')::numeric(12,2);
    else
      if v_variant_name<>'السعر الأساسي' then
        raise exception 'This menu item has no selectable size';
      end if;
      v_unit_price:=v_menu.price_egp;
    end if;
    if v_unit_price<0 then
      raise exception 'Menu price cannot be negative';
    end if;
    if coalesce(v_item->>'expected_unit_price','') !~ '^[0-9]+([.][0-9]{1,2})?
    v_addons_snapshot:='[]'::jsonb;
    v_seen_addons:='{}'::text[];
    if v_item ? 'addons' and jsonb_typeof(v_item->'addons') is distinct from 'array' then
      raise exception 'Selected add-ons must be an array';
    end if;
    if jsonb_array_length(coalesce(v_item->'addons','[]'::jsonb))>20 then
      raise exception 'Too many add-ons selected';
    end if;
    for v_selected_addon in
      select value from jsonb_array_elements(coalesce(v_item->'addons','[]'::jsonb))
    loop
      if jsonb_typeof(v_selected_addon) is distinct from 'object' then
        raise exception 'Invalid selected add-on';
      end if;
      v_addon_name:=trim(coalesce(v_selected_addon->>'name',''));
      if v_addon_name='' or char_length(v_addon_name)>120 or v_addon_name=any(v_seen_addons) then
        raise exception 'Invalid or repeated add-on selection';
      end if;
      select a.value into v_catalog_addon
      from jsonb_array_elements(coalesce(v_menu.addons,'[]'::jsonb)) a(value)
      where case
        when jsonb_typeof(a.value)='string' then a.value #>> '{}'
        else a.value->>'name'
      end = v_addon_name
      limit 1;
      if not found then
        raise exception 'An add-on is no longer available for %',v_menu.name;
      end if;
      if jsonb_typeof(v_catalog_addon)='string' then
        v_addon_price:=0;
      elsif nullif(v_catalog_addon->>'price','') is null then
        v_addon_price:=0;
      elsif (v_catalog_addon->>'price') ~ '^[0-9]+([.][0-9]{1,2})?$' then
        v_addon_price:=(v_catalog_addon->>'price')::numeric(12,2);
      else
        raise exception 'Restaurant add-on has an invalid price';
      end if;
      if v_addon_price<0 then
        raise exception 'Add-on price cannot be negative';
      end if;
      if coalesce(v_selected_addon->>'price','') !~ '^[0-9]+([.][0-9]{1,2})?
      v_extras_total:=v_extras_total+v_addon_price;
      v_addons_snapshot:=v_addons_snapshot||jsonb_build_array(
        jsonb_build_object('name',v_addon_name,'price',v_addon_price)
      );
    end loop;

    v_line_total:=round((v_unit_price+v_extras_total)*v_quantity,2);
    insert into public.restaurant_order_items(
      request_id,restaurant_organization_id,menu_item_id,item_name,variant_name,
      quantity,unit_price_egp,addons,extras_total_egp,line_total_egp
    ) values (
      v_request_id,p_restaurant_organization_id,v_menu.id,v_menu.name,v_variant_name,
      v_quantity,v_unit_price,v_addons_snapshot,v_extras_total,v_line_total
    );
  end loop;

  if v_item_count=0 then
    raise exception 'Food order must contain at least one menu item';
  end if;

  perform public.save_food_order_handoff(
    v_request_id,p_restaurant_organization_id,p_contact_name,p_contact_phone,
    p_dropoff_address,p_dropoff_latitude,p_dropoff_longitude,p_dropoff_city
  );

  return v_request_id;
end;
$$;

revoke all on function public.create_food_order_atomic(
  uuid,uuid,uuid,text,text,jsonb,text,text,text,double precision,double precision,text
) from public,anon;
grant execute on function public.create_food_order_atomic(
  uuid,uuid,uuid,text,text,jsonb,text,text,text,double precision,double precision,text
) to authenticated;

       or (v_item->>'expected_unit_price')::numeric(12,2)<>v_unit_price then
      raise exception 'Menu price changed. Refresh the menu and review your cart before ordering.';
    end if;

    v_extras_total:=0;
    v_addons_snapshot:='[]'::jsonb;
    v_seen_addons:='{}'::text[];
    if v_item ? 'addons' and jsonb_typeof(v_item->'addons') is distinct from 'array' then
      raise exception 'Selected add-ons must be an array';
    end if;
    if jsonb_array_length(coalesce(v_item->'addons','[]'::jsonb))>20 then
      raise exception 'Too many add-ons selected';
    end if;
    for v_selected_addon in
      select value from jsonb_array_elements(coalesce(v_item->'addons','[]'::jsonb))
    loop
      if jsonb_typeof(v_selected_addon) is distinct from 'object' then
        raise exception 'Invalid selected add-on';
      end if;
      v_addon_name:=trim(coalesce(v_selected_addon->>'name',''));
      if v_addon_name='' or char_length(v_addon_name)>120 or v_addon_name=any(v_seen_addons) then
        raise exception 'Invalid or repeated add-on selection';
      end if;
      select a.value into v_catalog_addon
      from jsonb_array_elements(coalesce(v_menu.addons,'[]'::jsonb)) a(value)
      where case
        when jsonb_typeof(a.value)='string' then a.value #>> '{}'
        else a.value->>'name'
      end = v_addon_name
      limit 1;
      if not found then
        raise exception 'An add-on is no longer available for %',v_menu.name;
      end if;
      if jsonb_typeof(v_catalog_addon)='string' then
        v_addon_price:=0;
      elsif nullif(v_catalog_addon->>'price','') is null then
        v_addon_price:=0;
      elsif (v_catalog_addon->>'price') ~ '^[0-9]+([.][0-9]{1,2})?$' then
        v_addon_price:=(v_catalog_addon->>'price')::numeric(12,2);
      else
        raise exception 'Restaurant add-on has an invalid price';
      end if;
      if v_addon_price<0 then
        raise exception 'Add-on price cannot be negative';
      end if;
      v_seen_addons:=array_append(v_seen_addons,v_addon_name);
      v_extras_total:=v_extras_total+v_addon_price;
      v_addons_snapshot:=v_addons_snapshot||jsonb_build_array(
        jsonb_build_object('name',v_addon_name,'price',v_addon_price)
      );
    end loop;

    v_line_total:=round((v_unit_price+v_extras_total)*v_quantity,2);
    insert into public.restaurant_order_items(
      request_id,restaurant_organization_id,menu_item_id,item_name,variant_name,
      quantity,unit_price_egp,addons,extras_total_egp,line_total_egp
    ) values (
      v_request_id,p_restaurant_organization_id,v_menu.id,v_menu.name,v_variant_name,
      v_quantity,v_unit_price,v_addons_snapshot,v_extras_total,v_line_total
    );
  end loop;

  if v_item_count=0 then
    raise exception 'Food order must contain at least one menu item';
  end if;

  perform public.save_food_order_handoff(
    v_request_id,p_restaurant_organization_id,p_contact_name,p_contact_phone,
    p_dropoff_address,p_dropoff_latitude,p_dropoff_longitude,p_dropoff_city
  );

  return v_request_id;
end;
$$;

revoke all on function public.create_food_order_atomic(
  uuid,uuid,uuid,text,text,jsonb,text,text,text,double precision,double precision,text
) from public,anon;
grant execute on function public.create_food_order_atomic(
  uuid,uuid,uuid,text,text,jsonb,text,text,text,double precision,double precision,text
) to authenticated;

         or (v_selected_addon->>'price')::numeric(12,2)<>v_addon_price then
        raise exception 'An add-on price changed. Refresh the menu and review your cart.';
      end if;
      v_seen_addons:=array_append(v_seen_addons,v_addon_name);
      v_extras_total:=v_extras_total+v_addon_price;
      v_addons_snapshot:=v_addons_snapshot||jsonb_build_array(
        jsonb_build_object('name',v_addon_name,'price',v_addon_price)
      );
    end loop;

    v_line_total:=round((v_unit_price+v_extras_total)*v_quantity,2);
    insert into public.restaurant_order_items(
      request_id,restaurant_organization_id,menu_item_id,item_name,variant_name,
      quantity,unit_price_egp,addons,extras_total_egp,line_total_egp
    ) values (
      v_request_id,p_restaurant_organization_id,v_menu.id,v_menu.name,v_variant_name,
      v_quantity,v_unit_price,v_addons_snapshot,v_extras_total,v_line_total
    );
  end loop;

  if v_item_count=0 then
    raise exception 'Food order must contain at least one menu item';
  end if;

  perform public.save_food_order_handoff(
    v_request_id,p_restaurant_organization_id,p_contact_name,p_contact_phone,
    p_dropoff_address,p_dropoff_latitude,p_dropoff_longitude,p_dropoff_city
  );

  return v_request_id;
end;
$$;

revoke all on function public.create_food_order_atomic(
  uuid,uuid,uuid,text,text,jsonb,text,text,text,double precision,double precision,text
) from public,anon;
grant execute on function public.create_food_order_atomic(
  uuid,uuid,uuid,text,text,jsonb,text,text,text,double precision,double precision,text
) to authenticated;

       or (v_item->>'expected_unit_price')::numeric(12,2)<>v_unit_price then
      raise exception 'Menu price changed. Refresh the menu and review your cart before ordering.';
    end if;

    v_extras_total:=0;
    v_addons_snapshot:='[]'::jsonb;
    v_seen_addons:='{}'::text[];
    if v_item ? 'addons' and jsonb_typeof(v_item->'addons') is distinct from 'array' then
      raise exception 'Selected add-ons must be an array';
    end if;
    if jsonb_array_length(coalesce(v_item->'addons','[]'::jsonb))>20 then
      raise exception 'Too many add-ons selected';
    end if;
    for v_selected_addon in
      select value from jsonb_array_elements(coalesce(v_item->'addons','[]'::jsonb))
    loop
      if jsonb_typeof(v_selected_addon) is distinct from 'object' then
        raise exception 'Invalid selected add-on';
      end if;
      v_addon_name:=trim(coalesce(v_selected_addon->>'name',''));
      if v_addon_name='' or char_length(v_addon_name)>120 or v_addon_name=any(v_seen_addons) then
        raise exception 'Invalid or repeated add-on selection';
      end if;
      select a.value into v_catalog_addon
      from jsonb_array_elements(coalesce(v_menu.addons,'[]'::jsonb)) a(value)
      where case
        when jsonb_typeof(a.value)='string' then a.value #>> '{}'
        else a.value->>'name'
      end = v_addon_name
      limit 1;
      if not found then
        raise exception 'An add-on is no longer available for %',v_menu.name;
      end if;
      if jsonb_typeof(v_catalog_addon)='string' then
        v_addon_price:=0;
      elsif nullif(v_catalog_addon->>'price','') is null then
        v_addon_price:=0;
      elsif (v_catalog_addon->>'price') ~ '^[0-9]+([.][0-9]{1,2})?$' then
        v_addon_price:=(v_catalog_addon->>'price')::numeric(12,2);
      else
        raise exception 'Restaurant add-on has an invalid price';
      end if;
      if v_addon_price<0 then
        raise exception 'Add-on price cannot be negative';
      end if;
      v_seen_addons:=array_append(v_seen_addons,v_addon_name);
      v_extras_total:=v_extras_total+v_addon_price;
      v_addons_snapshot:=v_addons_snapshot||jsonb_build_array(
        jsonb_build_object('name',v_addon_name,'price',v_addon_price)
      );
    end loop;

    v_line_total:=round((v_unit_price+v_extras_total)*v_quantity,2);
    insert into public.restaurant_order_items(
      request_id,restaurant_organization_id,menu_item_id,item_name,variant_name,
      quantity,unit_price_egp,addons,extras_total_egp,line_total_egp
    ) values (
      v_request_id,p_restaurant_organization_id,v_menu.id,v_menu.name,v_variant_name,
      v_quantity,v_unit_price,v_addons_snapshot,v_extras_total,v_line_total
    );
  end loop;

  if v_item_count=0 then
    raise exception 'Food order must contain at least one menu item';
  end if;

  perform public.save_food_order_handoff(
    v_request_id,p_restaurant_organization_id,p_contact_name,p_contact_phone,
    p_dropoff_address,p_dropoff_latitude,p_dropoff_longitude,p_dropoff_city
  );

  return v_request_id;
end;
$$;

revoke all on function public.create_food_order_atomic(
  uuid,uuid,uuid,text,text,jsonb,text,text,text,double precision,double precision,text
) from public,anon;
grant execute on function public.create_food_order_atomic(
  uuid,uuid,uuid,text,text,jsonb,text,text,text,double precision,double precision,text
) to authenticated;
