-- Security contracts for the support queue and partner invitation inbox.
\set ON_ERROR_STOP on
do $test$
declare
  x oid;
  d text;
begin
  x:=to_regprocedure('public.marsool_support_get_partner_assistance_queue()');
  if x is null
    or not (select prosecdef from pg_proc where oid=x)
    or not coalesce((select proconfig @> array['search_path=""'] from pg_proc where oid=x),false)
    or has_function_privilege('anon',x,'EXECUTE')
    or not has_function_privilege('authenticated',x,'EXECUTE') then
    raise exception 'Support partner-assistance queue security/ACL failed';
  end if;
  d:=pg_get_functiondef(x);
  if position('support.manage' in d)=0
    or position('requested_reason' in d)=0
    or position('current_offer_id' in d)=0
    or position('origin_snapshot' in d)>0
    or position('destination_snapshot' in d)>0 then
    raise exception 'Support queue must be permission-scoped and must not disclose addresses';
  end if;

  x:=to_regprocedure('public.marsool_partner_get_my_assistance_invitations()');
  if x is null
    or not (select prosecdef from pg_proc where oid=x)
    or not coalesce((select proconfig @> array['search_path=""'] from pg_proc where oid=x),false)
    or has_function_privilege('anon',x,'EXECUTE')
    or not has_function_privilege('authenticated',x,'EXECUTE') then
    raise exception 'Partner assistance invitation inbox security/ACL failed';
  end if;
  d:=pg_get_functiondef(x);
  if position('selected_partner_user_id' in d)=0
    or position('auth.uid' in d)=0
    or position('addresses_revealed' in d)=0
    or position('origin_snapshot' in d)>0
    or position('destination_snapshot' in d)>0 then
    raise exception 'Partner inbox must be selected-partner scoped and address-free';
  end if;
  if has_table_privilege('authenticated','public.marsool_partner_assistance','SELECT')
    or has_table_privilege('authenticated','public.marsool_partner_assistance_offers','SELECT') then
    raise exception 'Queue RPCs must not grant direct table access';
  end if;
end
$test$;
