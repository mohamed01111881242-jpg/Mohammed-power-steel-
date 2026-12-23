-- Run only after applying the proposed restaurant menu categories migration
-- to an isolated PostgreSQL/Supabase branch.
do $test$
declare
  v_missing integer;
  v_function text;
begin
  if to_regclass('public.restaurant_menu_categories') is null then
    raise exception 'restaurant_menu_categories table is missing';
  end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema='public' and table_name='restaurant_menu_items'
      and column_name='category_id' and data_type='uuid'
  ) then
    raise exception 'restaurant_menu_items.category_id is missing';
  end if;

  if not exists (
    select 1 from pg_class c
    join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public' and c.relname='restaurant_menu_categories'
      and c.relrowsecurity
  ) then
    raise exception 'RLS is not enabled on restaurant_menu_categories';
  end if;

  if not exists (
    select 1 from pg_trigger t
    join pg_class c on c.oid=t.tgrelid
    join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public' and c.relname='restaurant_menu_categories'
      and t.tgname='sync_restaurant_menu_category_name' and not t.tgisinternal
  ) then
    raise exception 'category rename synchronization trigger is missing';
  end if;

  if not exists (
    select 1 from pg_policies
    where schemaname='public' and tablename='restaurant_menu_categories'
      and policyname='restaurant_menu_categories_manager_all'
      and cmd='ALL' and 'authenticated'=any(roles)
  ) then
    raise exception 'manager CRUD RLS policy is missing';
  end if;

  if not exists (
    select 1 from pg_policies
    where schemaname='public' and tablename='restaurant_menu_categories'
      and policyname='restaurant_menu_categories_public_read'
      and cmd='SELECT' and 'anon'=any(roles)
  ) then
    raise exception 'public read RLS policy is missing';
  end if;

  if not has_table_privilege('anon','public.restaurant_menu_categories','SELECT')
     or not has_table_privilege('authenticated','public.restaurant_menu_categories','SELECT')
     or not has_table_privilege('authenticated','public.restaurant_menu_categories','INSERT')
     or not has_table_privilege('authenticated','public.restaurant_menu_categories','UPDATE')
     or not has_table_privilege('authenticated','public.restaurant_menu_categories','DELETE') then
    raise exception 'Data API table grants are incomplete';
  end if;

  select count(*) into v_missing
  from public.restaurant_menu_items
  where category_id is null;
  if v_missing > 0 then
    raise exception 'legacy category backfill incomplete: % menu items lack category_id', v_missing;
  end if;

  select pg_get_functiondef('public.commercial_public_tenant_storefront(text,text)'::regprocedure)
    into v_function;
  if position('categories' in v_function)=0 or position('category_id' in v_function)=0 then
    raise exception 'public storefront RPC does not expose managed categories';
  end if;
end
$test$;

select
  (select count(*) from public.restaurant_menu_categories) as categories,
  (select count(*) from public.restaurant_menu_items) as menu_items,
  (select count(*) from public.restaurant_menu_items where category_id is null) as unmapped_items;
