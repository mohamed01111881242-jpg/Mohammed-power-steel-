-- Security contract for atomic partner payable approval.
\set ON_ERROR_STOP on
do $test$
declare x oid; d text;
begin
 x:=to_regprocedure('public.marsool_support_approve_partner_payable(uuid)');
 if x is null
 or not (select prosecdef from pg_proc where oid=x)
 or not coalesce((select proconfig @> array['search_path=""'] from pg_proc where oid=x),false)
 or has_function_privilege('anon',x,'EXECUTE')
 or not has_function_privilege('authenticated',x,'EXECUTE') then
  raise exception 'Partner payable approval RPC security/ACL contract failed';
 end if;
 if has_table_privilege('authenticated','public.marsool_finance_ledger','SELECT')
 or has_table_privilege('authenticated','public.marsool_finance_ledger','INSERT')
 or has_table_privilege('authenticated','public.marsool_partner_assistance_events','INSERT') then
  raise exception 'Partner payable approval must not grant direct table access';
 end if;
 d:=pg_get_functiondef(x);
 if position('support.manage' in d)=0
 or position('for update' in lower(d))=0
 or position('partner_compensation_payable' in d)=0
 or position('positive_amount_is_payable_obligation' in d)=0
 or position('cash_paid' in d)=0
 or position('marsool_partner_assistance_offers' in d)=0
 or position('settlement_approved' in d)=0
 or position('insert into public.marsool_finance_ledger' in lower(d))=0
 or position('insert into public.marsool_partner_assistance_events' in lower(d))=0 then
  raise exception 'Partner payable approval missing atomic financial/audit safeguards';
 end if;
end
$test$;
