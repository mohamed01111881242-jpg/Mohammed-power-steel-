\set ON_ERROR_STOP on
do $test$
declare x oid; d text;
begin
 x:=to_regprocedure('public.marsool_support_get_partner_payable_status(uuid)');
 if x is null or not (select prosecdef from pg_proc where oid=x)
 or not coalesce((select proconfig @> array['search_path=""'] from pg_proc where oid=x),false)
 or has_function_privilege('anon',x,'EXECUTE')
 or not has_function_privilege('authenticated',x,'EXECUTE') then
  raise exception 'Partner payable status RPC security/ACL contract failed';
 end if;
 if has_table_privilege('authenticated','public.marsool_finance_ledger','SELECT')
 or has_table_privilege('authenticated','public.marsool_partner_assistance_events','SELECT') then
  raise exception 'Support status RPC must not grant direct ledger or audit reads';
 end if;
 d:=pg_get_functiondef(x);
 if position('support.manage' in d)=0 or position('partner_compensation_payable' in d)=0
 or position('settlement_approved' in d)=0 or position('audit_verified' in d)=0
 or position('cash_paid' in d)=0 or position('insert into' in lower(d))>0 then
  raise exception 'Partner payable status RPC must be permissioned, audit-verified and read-only';
 end if;
end
$test$;
