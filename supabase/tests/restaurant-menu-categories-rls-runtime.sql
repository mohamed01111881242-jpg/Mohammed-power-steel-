select set_config('test.other_category_id',(select id::text from public.restaurant_menu_categories where organization_id='22222222-2222-4222-8222-222222222222' limit 1),false);
set role anon;
do $anon$ declare v jsonb; r jsonb; begin
 if has_table_privilege('anon','public.restaurant_menu_categories','SELECT') then raise exception 'anon direct SELECT unexpectedly granted'; end if;
 v:=public.commercial_public_tenant_storefront('tenant-alpha',null); r:=v->'restaurants';
 if jsonb_array_length(r)<>1 or jsonb_array_length(r->0->'categories')<>1 or r->0->>'name'<>'مطعم ألف' then raise exception 'published storefront category isolation failed'; end if;
 if public.commercial_public_tenant_storefront('tenant-beta',null) is not null then raise exception 'unpublished tenant leaked'; end if;
end $anon$;
reset role;
set role authenticated; select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
do $owner$ declare c uuid; n integer; other_c uuid; begin
 select id into c from public.restaurant_menu_categories where organization_id='11111111-1111-4111-8111-111111111111' and name='وجبات';
 if c is null then raise exception 'owner cannot read own category'; end if;
 select count(*) into n from public.restaurant_menu_categories where organization_id='22222222-2222-4222-8222-222222222222';
 if n<>0 then raise exception 'cross-tenant category read allowed'; end if;
 other_c:=current_setting('test.other_category_id')::uuid;
 begin
  update public.restaurant_menu_items set category_id=other_c where id='33333333-3333-4333-8333-333333333333';
  raise exception 'cross-organization category FK allowed';
 exception when foreign_key_violation then null; end;
 update public.restaurant_menu_categories set name='الوجبات الرئيسية' where id=c;
 if not exists(select 1 from public.restaurant_menu_items where id='33333333-3333-4333-8333-333333333333' and category='الوجبات الرئيسية') then raise exception 'legacy category sync failed'; end if;
 update public.restaurant_menu_categories set name='cross write' where organization_id='22222222-2222-4222-8222-222222222222';
 get diagnostics n=row_count; if n<>0 then raise exception 'cross-tenant update allowed'; end if;
 begin
  insert into public.restaurant_menu_categories(organization_id,name) values('22222222-2222-4222-8222-222222222222','cross insert');
  raise exception 'cross-tenant insert allowed';
 exception when insufficient_privilege then null; end;
end $owner$; reset role;
set role authenticated;
select set_config('request.jwt.claim.sub','dddddddd-dddd-4ddd-8ddd-dddddddddddd',false);
do $manager_role$
declare v_id uuid;
begin
 insert into public.restaurant_menu_categories(organization_id,name,display_order)
 values('11111111-1111-4111-8111-111111111111','مشروبات',20) returning id into v_id;
 update public.restaurant_menu_categories set name='المشروبات' where id=v_id;
 if not exists(select 1 from public.restaurant_menu_categories where id=v_id and name='المشروبات') then
  raise exception 'restaurant manager cannot update a category';
 end if;
 delete from public.restaurant_menu_categories where id=v_id;
 if exists(select 1 from public.restaurant_menu_categories where id=v_id) then
  raise exception 'restaurant manager cannot delete an unused category';
 end if;
end
$manager_role$;
reset role;

set role authenticated; select set_config('request.jwt.claim.sub','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',false);
do $staff$ declare n integer; begin
 select count(*) into n from public.restaurant_menu_categories where organization_id='11111111-1111-4111-8111-111111111111';
 if n<>0 then raise exception 'staff can read categories'; end if;
 begin insert into public.restaurant_menu_categories(organization_id,name) values('11111111-1111-4111-8111-111111111111','unauthorized'); raise exception 'staff category insert allowed';
 exception when insufficient_privilege then null; end;
end $staff$; reset role;
set role authenticated; select set_config('request.jwt.claim.sub','cccccccc-cccc-4ccc-8ccc-cccccccccccc',false);
do $owner_b$ declare n integer; begin
 select count(*) into n from public.restaurant_menu_categories where organization_id='22222222-2222-4222-8222-222222222222';
 if n<>1 then raise exception 'tenant B cannot read own category'; end if;
end $owner_b$; reset role;
select 'PASS restaurant menu category RLS, role and public-storefront isolation matrix';
