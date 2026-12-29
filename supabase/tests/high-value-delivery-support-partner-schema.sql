do $test$
declare
  v_rls boolean;
  v_fn text;
  v_index text;
begin
  select c.relrowsecurity into v_rls
  from pg_class c join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='public' and c.relname='high_value_delivery_partner_assignments';
  if v_rls is distinct from true then raise exception 'Partner assignment RLS must be enabled'; end if;

  if has_table_privilege('anon','public.high_value_delivery_partner_assignments','select')
     or has_table_privilege('authenticated','public.high_value_delivery_partner_assignments','select')
     or has_table_privilege('authenticated','public.high_value_delivery_partner_assignments','insert')
     or has_table_privilege('authenticated','public.high_value_delivery_partner_assignments','update') then
    raise exception 'Direct client access to partner assignments must remain denied';
  end if;

  perform 'public.get_my_high_value_delivery_partner_support_status(uuid)'::regprocedure;
  perform 'public.support_get_high_value_delivery_partner_case(uuid)'::regprocedure;
  perform 'public.support_list_high_value_delivery_partner_candidates(uuid)'::regprocedure;

  select pg_get_functiondef('public.request_high_value_delivery_partner_support(uuid,text)'::regprocedure) into v_fn;
  if position('restaurant_order_items' in v_fn)=0
     or position('restaurant_order_delivery_fee_snapshots' in v_fn)=0
     or position('delivery_fee_piasters' in v_fn)=0
     or position('public.create_support_case(' in v_fn)=0 then
    raise exception 'Support request must derive value from trusted order snapshots and create a support case';
  end if;

  select pg_get_indexdef(i.indexrelid) into v_index
  from pg_index i
  join pg_class t on t.oid=i.indrelid
  join pg_class x on x.oid=i.indexrelid
  join pg_namespace n on n.oid=t.relnamespace
  where n.nspname='public' and t.relname='high_value_delivery_partner_assignments'
    and x.relname='high_value_delivery_one_active_partner_idx';
  if v_index is null or position('offered' in v_index)=0 or position('accepted' in v_index)=0 then
    raise exception 'Only one active assisting courier may exist per delivery';
  end if;

  select pg_get_functiondef('public.get_my_accepted_high_value_delivery_partner_task(uuid)'::regprocedure) into v_fn;
  if position('status = ''accepted''' in v_fn)=0 and position('status=''accepted''' in v_fn)=0 then
    raise exception 'Partner location disclosure must require accepted assignment';
  end if;

  select pg_get_functiondef('public.complete_high_value_delivery_partner_assistance(uuid)'::regprocedure) into v_fn;
  if position('status=''completed''' in v_fn)=0 then
    raise exception 'Partner completion must be isolated to the assistance assignment';
  end if;
end
$test$;
