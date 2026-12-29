-- Customer must approve the exact partner-accepted amount before address disclosure or settlement.
\set ON_ERROR_STOP on
do $test$
declare
  sig text;
  oid_value oid;
  def text;
begin
  foreach sig in array array[
    'public.marsool_customer_get_partner_compensation(uuid)',
    'public.marsool_customer_respond_partner_compensation(uuid,uuid,integer,boolean,text)',
    'public.marsool_partner_respond_compensation_offer(uuid,integer,boolean,text)',
    'public.marsool_partner_get_assistance_addresses(uuid)',
    'public.marsool_partner_start_assistance(uuid,text)',
    'public.marsool_support_preview_partner_settlement(uuid)',
    'public.marsool_support_approve_partner_payable(uuid)'
  ] loop
    oid_value:=to_regprocedure(sig);
    if oid_value is null then raise exception 'Missing customer consent gate RPC: %',sig; end if;
    if not (select prosecdef from pg_proc where oid=oid_value)
      or not coalesce((select proconfig @> array['search_path=""'] from pg_proc where oid=oid_value),false)
      or has_function_privilege('anon',oid_value,'EXECUTE')
      or not has_function_privilege('authenticated',oid_value,'EXECUTE') then
      raise exception 'Customer consent RPC security/ACL failure: %',sig;
    end if;
  end loop;
  if has_table_privilege('authenticated','public.marsool_partner_assistance','SELECT')
    or has_table_privilege('authenticated','public.marsool_partner_assistance','UPDATE')
    or has_table_privilege('authenticated','public.marsool_partner_assistance_events','SELECT')
    or has_table_privilege('authenticated','public.marsool_partner_assistance_offers','SELECT') then
    raise exception 'Customer consent must not expose direct table access';
  end if;
  def:=pg_get_functiondef('public.marsool_partner_get_assistance_addresses(uuid)'::regprocedure);
  if position('customer_consent_status' in def)=0 or position('customer_approved_at' in def)=0
    or position('customer_consent_offer_id' in def)=0 then
    raise exception 'Partner address disclosure is missing explicit customer approval gate';
  end if;
  def:=pg_get_functiondef('public.marsool_partner_start_assistance(uuid,text)'::regprocedure);
  if position('customer_consent_status' in def)=0 or position('customer_approved_at' in def)=0 then
    raise exception 'Partner start is missing customer approval gate';
  end if;
  def:=pg_get_functiondef('public.marsool_customer_get_partner_compensation(uuid)'::regprocedure);
  if position('customer_user_id' in def)=0 or position('support_terms' in def)=0
    or position('customer_action_required' in def)=0 then
    raise exception 'Customer disclosure must be scoped to order owner and show exact terms';
  end if;
  def:=pg_get_functiondef('public.marsool_customer_respond_partner_compensation(uuid,uuid,integer,boolean,text)'::regprocedure);
  if position('customer_user_id' in def)=0 or position('offer_version' in def)=0
    or position('customer_compensation_approved' in def)=0
    or position('customer_compensation_declined' in def)=0
    or position('payer' in def)=0 then
    raise exception 'Customer decision must be owner-scoped, version-bound and audited';
  end if;
  def:=pg_get_functiondef('public.marsool_support_approve_partner_payable(uuid)'::regprocedure);
  if position('customer_consent_status' in def)=0 or position('customer_approved_at' in def)=0
    or position('payer' in def)=0 then
    raise exception 'Payable approval is missing customer approval/payer evidence';
  end if;
end
$test$;
