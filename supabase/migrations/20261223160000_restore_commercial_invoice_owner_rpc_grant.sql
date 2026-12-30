-- Restore the authenticated execution grant for owner-guarded invoice issuance.
-- The function remains SECURITY DEFINER with an empty search_path and checks
-- private.is_platform_admin() internally. This migration only repairs its RPC ACL.
begin;

do $$
declare
  v_oid regprocedure := to_regprocedure(
    'public.commercial_owner_issue_invoice(uuid,numeric,timestamptz)'
  );
  v_def text;
  v_config text[];
  v_security_definer boolean;
begin
  if v_oid is null then
    raise exception 'commercial_owner_issue_invoice(uuid,numeric,timestamptz) is missing';
  end if;

  select p.prosecdef,p.proconfig,pg_get_functiondef(p.oid)
    into v_security_definer,v_config,v_def
  from pg_proc p where p.oid=v_oid;

  if not v_security_definer
     or not coalesce(v_config @> array['search_path=""']::text[],false)
     or position('private.is_platform_admin()' in v_def)=0 then
    raise exception 'invoice issuance RPC must remain owner-guarded SECURITY DEFINER with empty search_path';
  end if;
end;
$$;

revoke all on function public.commercial_owner_issue_invoice(uuid,numeric,timestamptz)
  from public,anon,authenticated;
grant execute on function public.commercial_owner_issue_invoice(uuid,numeric,timestamptz)
  to authenticated;

commit;
