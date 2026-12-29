\set ON_ERROR_STOP on
begin;
do $security$
declare x oid; d text;
begin
 x:=to_regprocedure('public.marsool_support_preview_freelance_settlement(uuid)');
 if x is null or not (select prosecdef from pg_proc where oid=x)
  or has_function_privilege('anon',x,'EXECUTE')
  or not has_function_privilege('authenticated',x,'EXECUTE') then
  raise exception 'Freelance settlement preview RPC ACL failed';
 end if;
 d:=pg_get_functiondef(x);
 if position('support.manage' in d)=0
  or position('request_status' in d)=0
  or position('consumed_at' in d)=0
  or position('freelance_delivery_code_verified' in d)=0
  or position('commission_policy_id' in d)=0
  or position('insert into public.marsool_finance_ledger' in lower(d))>0 then
  raise exception 'Settlement preview must validate proof and commission snapshot without writes';
 end if;

 x:=to_regprocedure('public.marsool_support_approve_freelance_payable(uuid)');
 if x is null or not (select prosecdef from pg_proc where oid=x)
  or has_function_privilege('anon',x,'EXECUTE')
  or not has_function_privilege('authenticated',x,'EXECUTE') then
  raise exception 'Freelance payable approval RPC ACL failed';
 end if;
 d:=pg_get_functiondef(x);
 if position('support.manage' in d)=0
  or position('for update' in lower(d))=0
  or position('freelance_delivery_code_verified' in d)=0
  or position('freelance_courier_payable' in d)=0
  or position('platform_commission_revenue' in d)=0
  or position('cash_paid' in d)=0
  or position('cash_collected' in d)=0 then
  raise exception 'Payable approval is missing proof, atomic ledger entries or no-cash semantics';
 end if;

 x:=to_regprocedure('public.marsool_freelance_get_my_payables()');
 if x is null or not (select prosecdef from pg_proc where oid=x)
  or has_function_privilege('anon',x,'EXECUTE')
  or not has_function_privilege('authenticated',x,'EXECUTE') then
  raise exception 'Freelance own-payables RPC ACL failed';
 end if;
 d:=pg_get_functiondef(x);
 if position('courier_user_id=v_actor' in d)=0
  or position('freelance_courier_payable' in d)=0
  or position('freelance' in d)=0 then
  raise exception 'Courier payable read is not owner scoped';
 end if;
 if has_table_privilege('authenticated','public.marsool_finance_ledger','SELECT')
  or has_table_privilege('authenticated','public.marsool_finance_ledger','INSERT')
  or has_table_privilege('authenticated','public.marsool_finance_ledger','UPDATE') then
  raise exception 'Authenticated users must not access the finance ledger directly';
 end if;
end
$security$;
rollback;
