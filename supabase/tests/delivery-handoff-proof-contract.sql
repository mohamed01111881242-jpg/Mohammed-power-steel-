-- Catalog-level contract for the production delivery handoff RPC.
-- This test does not create or mutate customer, courier, or delivery rows.
begin;

do $$
declare
  v_fn regprocedure := 'public.submit_delivery_handoff_proof(uuid,text,text,text,double precision,double precision,text,text,text)'::regprocedure;
  v_src text;
  v_security_definer boolean;
begin
  if v_fn is null then raise exception 'delivery proof RPC is missing'; end if;
  select pg_get_functiondef(v_fn), p.prosecdef
    into v_src, v_security_definer
  from pg_proc p where p.oid = v_fn;

  if not v_security_definer then
    raise exception 'delivery proof RPC must remain SECURITY DEFINER';
  end if;
  if position('for update' in lower(v_src)) = 0 then
    raise exception 'delivery assignment/code row locking is missing';
  end if;
  if position('v_code.used_at is not null' in lower(v_src)) = 0 then
    raise exception 'used handoff code must be rejected';
  end if;
  if position('v_code.expires_at<=now()' in lower(v_src)) = 0 then
    raise exception 'expired handoff code must be rejected';
  end if;
  if position('delivery_handoff_proofs' in lower(v_src)) = 0
     or position('returning id into v_proof' in lower(v_src)) = 0 then
    raise exception 'proof must be persisted and its id captured';
  end if;
  if position('delivery_assignment_events' in lower(v_src)) = 0
     or position('platform_delivery_events' in lower(v_src)) = 0 then
    raise exception 'both company and platform assignment events must be recorded';
  end if;
  if position('id in (v_request,v_parent_request)' in lower(v_src)) = 0 then
    raise exception 'both child delivery request and parent request must be considered';
  end if;
  if position('queue_maaref_notification' in lower(v_src)) = 0 then
    raise exception 'customer completion notification must be queued';
  end if;

  if has_table_privilege('authenticated','public.service_requests','UPDATE') then
    raise exception 'authenticated users must not directly update service_requests';
  end if;
  if has_table_privilege('anon','public.delivery_handoff_proofs','INSERT') then
    raise exception 'anon must not insert delivery handoff proofs';
  end if;
  if not has_function_privilege('authenticated',v_fn,'EXECUTE') then
    raise exception 'authenticated courier RPC execution grant is missing';
  end if;
  if has_function_privilege('anon',v_fn,'EXECUTE') then
    raise exception 'anon must not execute delivery proof RPC';
  end if;

  -- The standard completion RPC must remain stricter than a raw status update.
  declare
    v_complete regprocedure := 'public.complete_service_request(uuid)'::regprocedure;
    v_complete_src text;
    v_complete_definer boolean;
  begin
    select pg_get_functiondef(v_complete), p.prosecdef
      into v_complete_src, v_complete_definer
    from pg_proc p where p.oid = v_complete;
    if not v_complete_definer then
      raise exception 'complete_service_request must remain SECURITY DEFINER';
    end if;
    if position('v_status <> ''in_progress''' in v_complete_src) = 0 then
      raise exception 'completion RPC must reject requests outside in_progress';
    end if;
    if position('o.status = ''accepted''' in v_complete_src) = 0 then
      raise exception 'completion RPC must require an accepted offer';
    end if;
    if position('private.has_org_role' in v_complete_src) = 0 then
      raise exception 'completion RPC must enforce customer organization role';
    end if;
    if not has_function_privilege('authenticated',v_complete,'EXECUTE')
       or has_function_privilege('anon',v_complete,'EXECUTE') then
      raise exception 'completion RPC execute grants are not correctly scoped';
    end if;
  end;

  if not exists (
    select 1 from pg_constraint c
    where c.conrelid='public.delivery_handoff_proofs'::regclass
      and c.contype='u'
      and pg_get_constraintdef(c.oid) ilike '%assignment_source, assignment_id%'
  ) then
    raise exception 'one-proof-per-assignment uniqueness constraint is missing';
  end if;
end $$;

rollback;
