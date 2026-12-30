-- Structural checks for the commercial finance layer.
-- Run only on an isolated PostgreSQL database after the full feature migration chain.

do $$
declare
  v_name text;
  v_oid regprocedure;
  v_def text;
  v_inner_oid regprocedure;
  v_inner_def text;
  v_inner_config text[];
begin
  foreach v_name in array array[
    'commercial_owner_set_reseller_financial_terms(uuid,text,numeric,text)',
    'commercial_owner_issue_invoice(uuid,numeric,timestamptz)',
    'commercial_reseller_report_collection(uuid,numeric,text,text)',
    'commercial_owner_review_collection_report(uuid,text,text)',
    'commercial_owner_confirm_central_payment(uuid,numeric,text)',
    'commercial_reseller_report_remittance(uuid,numeric,text)',
    'commercial_owner_review_remittance(uuid,text,text)',
    'commercial_owner_financial_dashboard()',
    'commercial_reseller_financial_dashboard()'
  ] loop
    v_oid := to_regprocedure('public.' || v_name);
    if v_oid is null then raise exception 'missing finance RPC: %',v_name; end if;
    if not exists(select 1 from pg_proc p where p.oid=v_oid and p.prosecdef
      and p.proconfig @> array['search_path=""']::text[]) then
      raise exception 'finance RPC must be SECURITY DEFINER with empty search_path: %',v_name;
    end if;
    if has_function_privilege('anon',v_oid,'EXECUTE') then
      raise exception 'anon execute is forbidden: %',v_name;
    end if;
    if not has_function_privilege('authenticated',v_oid,'EXECUTE') then
      raise exception 'authenticated execute grant missing: %',v_name;
    end if;
    if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
      where p.oid=v_oid and a.grantee=0 and a.privilege_type='EXECUTE') then
      raise exception 'PUBLIC execute is forbidden: %',v_name;
    end if;
  end loop;

  if not exists(select 1 from pg_trigger where tgrelid='commercial.financial_ledger'::regclass
    and tgname='commercial_financial_ledger_immutable' and not tgisinternal) then
    raise exception 'append-only financial ledger trigger missing';
  end if;
  if not exists(select 1 from pg_trigger where tgrelid='commercial.reseller_financial_terms_history'::regclass
    and tgname='commercial_financial_terms_history_immutable' and not tgisinternal) then
    raise exception 'append-only financial terms history trigger missing';
  end if;
  if not exists(select 1 from pg_trigger where tgrelid='commercial.reseller_financial_terms'::regclass
    and tgname='commercial_reseller_financial_terms_history' and not tgisinternal) then
    raise exception 'financial terms history capture trigger missing';
  end if;

  if exists(
    select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='commercial' and c.relkind in ('r','p')
      and (has_table_privilege('anon',c.oid,'SELECT') or has_table_privilege('anon',c.oid,'INSERT')
        or has_table_privilege('anon',c.oid,'UPDATE') or has_table_privilege('anon',c.oid,'DELETE')
        or has_table_privilege('authenticated',c.oid,'SELECT') or has_table_privilege('authenticated',c.oid,'INSERT')
        or has_table_privilege('authenticated',c.oid,'UPDATE') or has_table_privilege('authenticated',c.oid,'DELETE'))
  ) then raise exception 'commercial tables must remain inaccessible directly'; end if;

  v_oid:=to_regprocedure('public.commercial_owner_issue_invoice(uuid,numeric,timestamptz)');
  v_def:=pg_get_functiondef(v_oid);
  if position('collection_mode_snapshot' in v_def)=0 or position('commission_value_snapshot' in v_def)=0
     or position('financial_ledger' in v_def)=0 then
    raise exception 'invoice issue must snapshot collection mode and commission terms and post ledger event';
  end if;

  v_oid:=to_regprocedure('public.commercial_reseller_report_collection(uuid,numeric,text,text)');
  v_def:=pg_get_functiondef(v_oid);
  if position('auth.uid()' in v_def)=0 or position('v_invoice.collection_mode_snapshot <> ''reseller''' in v_def)=0
     or position('reseller_collection_reported' in v_def)=0 then
    raise exception 'reseller collection report must be identity-scoped and limited to reseller collection mode';
  end if;

  v_oid:=to_regprocedure('public.commercial_owner_confirm_central_payment(uuid,numeric,text)');
  v_def:=pg_get_functiondef(v_oid);
  if position('private.is_platform_admin()' in v_def)=0
     or position('collection_mode_snapshot not in (''central'',''direct'')' in v_def)=0 then
    raise exception 'central payments must be owner-confirmed and mode-restricted';
  end if;

  v_oid:=to_regprocedure('public.commercial_reseller_report_remittance(uuid,numeric,text)');
  v_def:=pg_get_functiondef(v_oid);
  if position('auth.uid()' in v_def)=0 or position('v_invoice.maaref_due_amount' in v_def)=0
     or position('reseller_remittance_reported' in v_def)=0 then
    raise exception 'reseller remittance report must be scoped and capped at Maaref due';
  end if;

  v_oid:=to_regprocedure('public.commercial_owner_review_remittance(uuid,text,text)');
  v_def:=pg_get_functiondef(v_oid);
  if position('private.is_platform_admin()' in v_def)=0
     or position('reseller_remittance_confirmed' in v_def)=0 then
    raise exception 'remittance must be separately confirmed by platform owner';
  end if;

  -- The reseller dashboard may either contain its scoped queries directly or
  -- delegate to a private SECURITY DEFINER helper. In the delegated design,
  -- verify both the public identity gate and every reseller-owned data filter.
  v_oid:=to_regprocedure('public.commercial_reseller_financial_dashboard()');
  if v_oid is null then
    raise exception 'reseller finance dashboard RPC is missing';
  end if;
  v_def:=pg_get_functiondef(v_oid);

  if position('commercial_reseller_financial_dashboard_unfiltered()' in v_def)>0 then
    v_inner_oid:=to_regprocedure('public.commercial_reseller_financial_dashboard_unfiltered()');
    if v_inner_oid is null then
      raise exception 'reseller finance dashboard private helper is missing';
    end if;

    select pg_get_functiondef(p.oid),p.proconfig
      into v_inner_def,v_inner_config
    from pg_proc p where p.oid=v_inner_oid;

    if not coalesce(v_inner_config @> array['search_path=""']::text[],false)
       or position('auth.uid()' in v_inner_def)=0
       or position('r.owner_user_id=auth.uid()' in v_inner_def)=0
       or position('i.reseller_id=v_reseller_id' in v_inner_def)=0
       or position('cr.reseller_id=v_reseller_id' in v_inner_def)=0
       or position('s.reseller_id=v_reseller_id' in v_inner_def)=0
       or position('fl.reseller_id=v_reseller_id' in v_inner_def)=0 then
      raise exception 'private reseller finance helper must authenticate identity and scope every financial collection';
    end if;

    if has_function_privilege('authenticated',v_inner_oid,'EXECUTE')
       or has_function_privilege('anon',v_inner_oid,'EXECUTE')
       or exists(
         select 1 from pg_proc p
         cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
         where p.oid=v_inner_oid and a.grantee=0 and a.privilege_type='EXECUTE'
       ) then
      raise exception 'private reseller finance helper must not be directly executable by clients';
    end if;
  else
    if position('r.owner_user_id=auth.uid()' in v_def)=0
       or position('i.reseller_id=v_reseller_id' in v_def)=0
       or position('fl.reseller_id=v_reseller_id' in v_def)=0 then
      raise exception 'reseller finance dashboard must filter invoices and ledger by authenticated reseller';
    end if;
  end if;
end;
$$;

-- Runtime tests still required:
-- 1. Non-owner cannot issue invoices, set commissions, verify collections or confirm remittances.
-- 2. Reseller A cannot report collections/remittances or view financial records belonging to reseller B.
-- 3. A reseller's unverified collection report never marks a customer invoice paid.
-- 4. Rejected collection reports do not count toward verified customer payments.
-- 5. A reseller's remittance report never becomes confirmed until owner review.
-- 6. Central/direct invoices cannot be reported by reseller collection RPC.
-- 7. Reseller-collected invoices cannot be confirmed through central-payment RPC.
-- 8. Commission terms are snapshotted; later changes do not alter existing invoices.
-- 9. Concurrent reports cannot exceed invoice or Maaref-due amounts.
-- 10. Financial ledger and terms history reject UPDATE and DELETE.
-- 11. No direct anon/authenticated access to commercial tables.
