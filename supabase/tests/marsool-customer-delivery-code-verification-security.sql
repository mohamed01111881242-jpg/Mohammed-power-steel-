\set ON_ERROR_STOP on
begin;
do $security$
declare x oid; v text;
begin
 x:=to_regprocedure('public.marsool_customer_issue_delivery_code(uuid)');
 if x is null or not (select prosecdef from pg_proc where oid=x)
  or has_function_privilege('anon',x,'EXECUTE')
  or not has_function_privilege('authenticated',x,'EXECUTE') then
  raise exception 'Customer delivery-code issue RPC ACL failed';
 end if;
 x:=to_regprocedure('public.marsool_freelance_confirm_delivery(uuid,text,text)');
 if x is null or not (select prosecdef from pg_proc where oid=x)
  or has_function_privilege('anon',x,'EXECUTE')
  or not has_function_privilege('authenticated',x,'EXECUTE') then
  raise exception 'Freelance delivery confirmation RPC ACL failed';
 end if;
 if has_table_privilege('authenticated','private.marsool_delivery_verification','SELECT')
  or has_table_privilege('authenticated','private.marsool_delivery_verification','INSERT')
  or has_table_privilege('authenticated','private.marsool_delivery_verification','UPDATE') then
  raise exception 'Delivery verification records must remain private';
 end if;
 if not exists(select 1 from pg_trigger where tgname='marsool_delivery_requires_verified_code' and not tgisinternal) then
  raise exception 'Verified delivery-code status guard is missing';
 end if;
 v:=pg_get_functiondef(to_regprocedure('public.marsool_freelance_confirm_delivery(uuid,text,text)'));
 if position('attempts+1>=5' in v)=0
  or position('interval ''15 minutes''' in v)=0
  or position('md5(v_code.code_salt::text||'':''||trim(p_delivery_code))' in v)=0 then
  raise exception 'Delivery code brute-force protections or salted verification are missing';
 end if;
 v:=pg_get_functiondef(to_regprocedure('public.marsool_customer_issue_delivery_code(uuid)'));
 if position('courier_kind=''freelance''' in v)=0
  or position('assignment_status=''accepted''' in v)=0
  or position('interval ''30 minutes''' in v)=0
  or position('interval ''60 seconds''' in v)=0
  or position('issue_count_in_window>=5' in v)=0 then
  raise exception 'Delivery code expiry, resend cooldown or issue limit is missing';
 end if;
end
$security$;
rollback;
