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

  -- The compatibility wrapper resolves the current offer; the version-bound
  -- response RPC enforces invitee ownership, expiry and the exact decision.
  v_def := pg_get_functiondef('public.marsool_partner_respond_assistance(uuid,boolean,text)'::regprocedure);
  if position('marsool_partner_assistance_offers' in v_def) = 0
     or position('partner_user_id' in v_def) = 0 then
    raise exception 'Partner response wrapper must resolve only the caller current offer';
  end if;

  v_def := pg_get_functiondef('public.marsool_partner_respond_compensation_offer(uuid,integer,boolean,text)'::regprocedure);
  if position('selected_partner_user_id' in v_def) = 0
     or position('expires_at' in v_def) = 0
     or position('partner_accepted' in v_def) = 0
     or position('partner_declined' in v_def) = 0 then
    raise exception 'Exact partner response RPC is missing invitee, expiry, or response guards';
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


-- Start/end RPC authorization and immutable responsibility boundary.
do $start_end_security$
declare
  v_signature text;
  v_oid oid;
  v_def text;
begin
  foreach v_signature in array array[
    'public.marsool_partner_start_assistance(uuid,text)',
    'public.marsool_partner_end_assistance(uuid,text,text)'
  ]
  loop
    v_oid := to_regprocedure(v_signature);
    if v_oid is null then
      raise exception 'Missing Marsool start/end RPC: %', v_signature;
    end if;
    if not (select prosecdef from pg_proc where oid = v_oid)
       or not coalesce((select proconfig @> array['search_path=""'] from pg_proc where oid = v_oid), false) then
      raise exception 'Start/end RPC must be SECURITY DEFINER with empty search_path: %', v_signature;
    end if;
    if has_function_privilege('anon',v_oid,'EXECUTE')
       or not has_function_privilege('authenticated',v_oid,'EXECUTE') then
      raise exception 'Start/end RPC ACL must be authenticated-only: %', v_signature;
    end if;
  end loop;

  v_def := pg_get_functiondef('public.marsool_partner_start_assistance(uuid,text)'::regprocedure);
  if position('selected_partner_user_id' in v_def)=0
     or position('addresses_revealed_at' in v_def)=0
     or position('primary_assignment_id' in v_def)=0
     or position('request_status' in v_def)=0
     or position('assistance_started' in v_def)=0 then
    raise exception 'Start RPC lost partner, address, original-request, or primary-assignment guards';
  end if;

  v_def := pg_get_functiondef('public.marsool_partner_end_assistance(uuid,text,text)'::regprocedure);
  if position('selected_partner_user_id' in v_def)=0
     or position('end_reason' in v_def)=0
     or position('assistance_ended' in v_def)=0
     or position('assistance_status' in v_def)=0 then
    raise exception 'End RPC lost partner ownership, reason, state, or audit guard';
  end if;

  if has_table_privilege('authenticated','public.marsool_partner_assistance','UPDATE')
     or has_table_privilege('authenticated','public.marsool_partner_assistance_events','INSERT')
     or has_table_privilege('authenticated','public.marsool_partner_assistance_offers','SELECT')
     or has_table_privilege('authenticated','public.marsool_partner_assistance_offers','INSERT')
     or has_table_privilege('authenticated','public.marsool_partner_assistance_offers','UPDATE')
     or has_table_privilege('anon','public.marsool_partner_assistance_offers','SELECT') then
    raise exception 'Start/end implementation must not grant direct table writes';
  end if;
end
$start_end_security$;
