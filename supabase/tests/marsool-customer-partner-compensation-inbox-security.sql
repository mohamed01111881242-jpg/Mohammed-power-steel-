-- Security contract for the customer partner-compensation inbox.
\set ON_ERROR_STOP on
do $test$
declare
  x oid;
  d text;
begin
  x:=to_regprocedure('public.marsool_customer_get_partner_compensation_inbox()');
  if x is null
    or not (select prosecdef from pg_proc where oid=x)
    or not coalesce((select proconfig @> array['search_path=""'] from pg_proc where oid=x),false)
    or has_function_privilege('anon',x,'EXECUTE')
    or not has_function_privilege('authenticated',x,'EXECUTE') then
    raise exception 'Customer partner-compensation inbox security/ACL failed';
  end if;
  if has_table_privilege('authenticated','public.marsool_partner_assistance','SELECT')
    or has_table_privilege('authenticated','public.marsool_partner_assistance_offers','SELECT')
    or has_table_privilege('authenticated','public.marsool_delivery_requests','SELECT') then
    raise exception 'Customer inbox must not grant direct table access';
  end if;
  d:=pg_get_functiondef(x);
  if position('customer_user_id' in d)=0
    or position('customer_consent_offer_id' in d)=0
    or position('offer_status' in d)=0
    or position('compensation_snapshot' in d)=0
    or position('support_terms' in d)=0
    or position('customer_action_required' in d)=0
    or position('origin_snapshot' in d)>0
    or position('destination_snapshot' in d)>0 then
    raise exception 'Customer inbox is not owner-scoped or leaks address data / omits exact terms';
  end if;
end
$test$;
