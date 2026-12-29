\set ON_ERROR_STOP on
begin;
do $security$
declare
  v_oid oid;
  v_def text;
begin
  v_oid:=to_regprocedure('public.marsool_customer_create_draft_request(text,jsonb,jsonb,jsonb,text)');
  if v_oid is null or not (select prosecdef from pg_proc where oid=v_oid)
     or not coalesce((select proconfig @> array['search_path=""'] from pg_proc where oid=v_oid),false)
     or has_function_privilege('anon',v_oid,'EXECUTE')
     or not has_function_privilege('authenticated',v_oid,'EXECUTE') then
    raise exception 'Customer draft request RPC security contract failed';
  end if;
  if has_table_privilege('authenticated','public.marsool_delivery_requests','SELECT')
     or has_table_privilege('authenticated','public.marsool_delivery_requests','INSERT')
     or has_table_privilege('authenticated','public.marsool_delivery_requests','UPDATE') then
    raise exception 'Customer request table must remain closed to direct client access';
  end if;
  v_def:=pg_get_functiondef(v_oid);
  if position('quoted_fare' in v_def)=0 or position('quoted_distance_km' in v_def)=0
     or position('next_step' in v_def)=0 or position('request_status' in v_def)=0 then
    raise exception 'Draft intake must not accept a client-set fare or dispatch directly';
  end if;
  if not has_function_privilege('authenticated','public.marsool_customer_get_my_requests()','EXECUTE')
     or has_function_privilege('anon','public.marsool_customer_get_my_requests()','EXECUTE') then
    raise exception 'Customer own-request read RPC ACL failed';
  end if;
end
$security$;

insert into auth.users(id) values('95200000-0000-4000-8000-000000000001') on conflict(id) do nothing;
set local role authenticated;
select set_config('request.jwt.claim.sub','95200000-0000-4000-8000-000000000001',true);
do $runtime$
declare
  v_first jsonb;
  v_replay jsonb;
  v_id uuid;
  v_count integer;
begin
  v_first:=public.marsool_customer_create_draft_request(
    'parcel',
    '{"address":"Pickup 1","city":"Cairo","latitude":30.05,"longitude":31.25}'::jsonb,
    '{"address":"Dropoff 2","city":"Cairo","latitude":30.06,"longitude":31.26}'::jsonb,
    '{"category":"documents","size":"small"}'::jsonb,
    'customer-draft-runtime-001'
  );
  v_id:=(v_first->>'request_id')::uuid;
  if v_first->>'status'<>'draft' or v_first->'quoted_fare'<>'null'::jsonb
     or v_first->'quoted_distance_km'<>'null'::jsonb then
    raise exception 'Draft must not contain a fare or distance quote';
  end if;
  v_replay:=public.marsool_customer_create_draft_request(
    'parcel',
    '{"address":"Pickup 1","city":"Cairo","latitude":30.05,"longitude":31.25}'::jsonb,
    '{"address":"Dropoff 2","city":"Cairo","latitude":30.06,"longitude":31.26}'::jsonb,
    '{"category":"documents","size":"small"}'::jsonb,
    'customer-draft-runtime-001'
  );
  if (v_replay->>'request_id')::uuid<>v_id or v_replay->>'replayed'<>'true' then
    raise exception 'Customer request idempotent replay failed';
  end if;
  select count(*) into v_count from public.marsool_customer_get_my_requests() where request_id=v_id;
  if v_count<>1 then raise exception 'Customer must read exactly their own created request'; end if;
  begin
    perform public.marsool_customer_create_draft_request(
      'parcel',
      '{"address":"Other pickup","latitude":30.05,"longitude":31.25}'::jsonb,
      '{"address":"Other dropoff","latitude":30.06,"longitude":31.26}'::jsonb,
      '{"category":"documents"}'::jsonb,
      'customer-draft-runtime-001'
    );
    raise exception 'Idempotency key accepted different request payload';
  exception when others then
    if sqlerrm='Idempotency key accepted different request payload' then raise; end if;
  end;
end
$runtime$;
rollback;
