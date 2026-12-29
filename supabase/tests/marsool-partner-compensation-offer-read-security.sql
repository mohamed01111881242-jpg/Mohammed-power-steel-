-- Security contract for the partner-scoped compensation offer read RPC.
\set ON_ERROR_STOP on
do $test$
declare x oid; d text;
begin
 x:=to_regprocedure('public.marsool_partner_get_compensation_offer(uuid)');
 if x is null or not (select prosecdef from pg_proc where oid=x)
 or not coalesce((select proconfig @> array['search_path=""'] from pg_proc where oid=x),false)
 or has_function_privilege('anon',x,'EXECUTE')
 or not has_function_privilege('authenticated',x,'EXECUTE') then
  raise exception 'Partner compensation offer read RPC security contract failed';
 end if;
 if has_table_privilege('authenticated','public.marsool_partner_assistance_offers','SELECT')
 or has_table_privilege('anon','public.marsool_partner_assistance_offers','SELECT') then
  raise exception 'Compensation offers must not be directly readable';
 end if;
 d:=pg_get_functiondef(x);
 if position('selected_partner_user_id' in d)=0
 or position('partner_user_id' in d)=0
 or position('support_terms' in d)=0
 or position('origin_snapshot' in d)>0
 or position('destination_snapshot' in d)>0
 or position('addresses_revealed_at' in d)>0 then
  raise exception 'Read RPC must be partner-bound and must not expose address/request snapshots';
 end if;
end
$test$;
