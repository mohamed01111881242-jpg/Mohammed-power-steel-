-- Static authorization and disclosure gate for Marsool partner-assistance lifecycle RPCs.
do $test$
declare
  v_signature text;
  v_def text;
  v_oid oid;
begin
  foreach v_signature in array array[
    'public.marsool_request_partner_assistance(uuid,text,text)',
    'public.marsool_support_offer_partner(uuid,uuid,timestamp with time zone,text)',
    'public.marsool_partner_respond_assistance(uuid,boolean,text)',
    'public.marsool_partner_get_assistance_addresses(uuid)'
  ]
  loop
    v_oid := to_regprocedure(v_signature);
    if v_oid is null then
      raise exception 'Missing Marsool lifecycle RPC: %', v_signature;
    end if;
    if not (select prosecdef from pg_proc where oid = v_oid) then
      raise exception 'Marsool lifecycle RPC must be SECURITY DEFINER: %', v_signature;
    end if;
    if not coalesce((select proconfig @> array['search_path=""'] from pg_proc where oid = v_oid), false) then
      raise exception 'Marsool lifecycle RPC must pin an empty search_path: %', v_signature;
    end if;
    if has_function_privilege('anon', v_oid, 'EXECUTE')
       or exists (
         select 1
         from pg_proc p,
              lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
         where p.oid = v_oid
           and a.grantee = 0
           and a.privilege_type = 'EXECUTE'
       ) then
      raise exception 'Anonymous or PUBLIC execution remains enabled: %', v_signature;
    end if;
    if not has_function_privilege('authenticated', v_oid, 'EXECUTE') then
      raise exception 'Authenticated RPC execution grant is missing: %', v_signature;
    end if;
  end loop;

  if has_table_privilege('authenticated','public.marsool_partner_assistance','SELECT')
     or has_table_privilege('authenticated','public.marsool_partner_assistance','INSERT')
     or has_table_privilege('authenticated','public.marsool_partner_assistance_events','SELECT')
     or has_table_privilege('authenticated','public.marsool_partner_assistance_events','INSERT')
     or has_table_privilege('anon','public.marsool_partner_assistance','SELECT')
     or has_table_privilege('anon','public.marsool_partner_assistance_events','SELECT') then
    raise exception 'Direct client table access must remain revoked';
  end if;

  v_def := pg_get_functiondef('public.marsool_support_offer_partner(uuid,uuid,timestamptz,text)'::regprocedure);
  if position('support.manage' in v_def) = 0
     or position('approval_status' in v_def) = 0
     or position('membership_status' in v_def) = 0
     or position('contract_status' in v_def) = 0 then
    raise exception 'Support offer RPC is missing support authorization or courier eligibility checks';
  end if;

  v_def := pg_get_functiondef('public.marsool_partner_respond_assistance(uuid,boolean,text)'::regprocedure);
  if position('selected_partner_user_id' in v_def) = 0
     or position('offer_expires_at' in v_def) = 0
     or position('partner_accepted' in v_def) = 0
     or position('partner_declined' in v_def) = 0 then
    raise exception 'Partner response RPC is missing invitee, expiry, or response guards';
  end if;

  v_def := pg_get_functiondef('public.marsool_partner_get_assistance_addresses(uuid)'::regprocedure);
  if position('selected_partner_user_id' in v_def) = 0
     or position('accepted_at' in v_def) = 0
     or position('addresses_revealed' in v_def) = 0 then
    raise exception 'Address disclosure RPC is missing post-acceptance authorization and audit';
  end if;

  if exists (
    select 1 from pg_policies
    where schemaname = 'public'
      and tablename in ('marsool_partner_assistance','marsool_partner_assistance_events')
  ) then
    raise exception 'Marsool assistance tables must not gain direct client policies';
  end if;
end
$test$;
