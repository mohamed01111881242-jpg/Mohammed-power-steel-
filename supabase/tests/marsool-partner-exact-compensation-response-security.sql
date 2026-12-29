-- Static security contract for exact-version compensation response.
\set ON_ERROR_STOP on
do $test$
declare x oid; d text;
begin
 x:=to_regprocedure('public.marsool_partner_respond_compensation_offer(uuid,integer,boolean,text)');
 if x is null or not (select prosecdef from pg_proc where oid=x)
 or not coalesce((select proconfig @> array['search_path=""'] from pg_proc where oid=x),false)
 or has_function_privilege('anon',x,'EXECUTE')
 or not has_function_privilege('authenticated',x,'EXECUTE') then
  raise exception 'Exact-version response RPC security/ACL contract failed';
 end if;
 if has_table_privilege('authenticated','public.marsool_partner_assistance_offers','SELECT')
 or has_table_privilege('authenticated','public.marsool_partner_assistance_offers','UPDATE')
 or has_table_privilege('authenticated','public.marsool_partner_assistance_events','INSERT') then
  raise exception 'Direct client table access was granted';
 end if;
 d:=pg_get_functiondef(x);
 if position('p_offer_version' in d)=0 or position('p_offer_id' in d)=0
 or position('selected_partner_user_id' in d)=0 or position('expires_at' in d)=0
 or position('compensation_agreed' in d)=0 then
  raise exception 'Exact offer, invitee, expiry or agreement binding missing';
 end if;
 d:=pg_get_functiondef('public.marsool_partner_respond_assistance(uuid,boolean,text)'::regprocedure);
 if position('marsool_partner_respond_compensation_offer' in d)=0 then
  raise exception 'Legacy response entry point does not delegate to version-bound RPC';
 end if;
end
$test$;
