-- Security contract for read-only partner settlement preview.
\set ON_ERROR_STOP on
do $test$
declare x oid; d text;
begin
 x:=to_regprocedure('public.marsool_support_preview_partner_settlement(uuid)');
 if x is null or not (select prosecdef from pg_proc where oid=x)
 or not coalesce((select proconfig @> array['search_path=""'] from pg_proc where oid=x),false)
 or has_function_privilege('anon',x,'EXECUTE')
 or not has_function_privilege('authenticated',x,'EXECUTE') then
  raise exception 'Settlement preview RPC security/ACL contract failed';
 end if;
 if has_table_privilege('authenticated','public.marsool_finance_ledger','SELECT')
 or has_table_privilege('authenticated','public.marsool_finance_ledger','INSERT')
 or has_table_privilege('authenticated','public.marsool_partner_assistance_events','INSERT') then
  raise exception 'Settlement preview must not grant direct ledger or audit access';
 end if;
 d:=pg_get_functiondef(x);
 if position('support.manage' in d)=0
 or position('assistance_status' in d)=0
 or position('compensation_snapshot' in d)=0
 or position('marsool_partner_assistance_offers' in d)=0
 or position('marsool_company_courier_memberships' in d)=0
 or position('marsool_finance_ledger' in d)=0
 or position('insert into public.marsool_finance_ledger' in lower(d))>0
 or position('insert into public.marsool_partner_assistance_events' in lower(d))>0 then
  raise exception 'Settlement preview is missing eligibility checks or is not read-only';
 end if;
end
$test$;
