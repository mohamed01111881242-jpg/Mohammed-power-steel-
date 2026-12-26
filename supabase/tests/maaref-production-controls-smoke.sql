-- Runs only against the disposable PostgreSQL service in CI.
insert into auth.users(id) values
 ('10000000-0000-4000-8000-000000000001'),
 ('20000000-0000-4000-8000-000000000002')
on conflict (id) do nothing;

do $$
declare
  v_a uuid := '10000000-0000-4000-8000-000000000001';
  v_b uuid := '20000000-0000-4000-8000-000000000002';
begin
  if not public.consume_maaref_ai_rate_limit(v_a,'platform-assistant',2,60) then
    raise exception 'first AI request should be allowed';
  end if;
  if not public.consume_maaref_ai_rate_limit(v_a,'platform-assistant',2,60) then
    raise exception 'second AI request should be allowed';
  end if;
  if public.consume_maaref_ai_rate_limit(v_a,'platform-assistant',2,60) then
    raise exception 'third AI request should be rate limited';
  end if;
  if not public.consume_maaref_ai_rate_limit(v_b,'platform-assistant',2,60) then
    raise exception 'rate limit must be isolated per user';
  end if;
  if not public.consume_maaref_ai_rate_limit(v_a,'ai-negotiator',2,60) then
    raise exception 'rate limit must be isolated per AI action';
  end if;
  if has_function_privilege('anon','public.consume_maaref_ai_rate_limit(uuid,text,integer,integer)','EXECUTE') then
    raise exception 'anon must not execute the AI limiter';
  end if;
  if has_function_privilege('authenticated','public.consume_maaref_ai_rate_limit(uuid,text,integer,integer)','EXECUTE') then
    raise exception 'authenticated must not execute the AI limiter';
  end if;
  if not has_function_privilege('service_role','public.consume_maaref_ai_rate_limit(uuid,text,integer,integer)','EXECUTE') then
    raise exception 'service_role must execute the AI limiter';
  end if;
  if not (select relrowsecurity from pg_class where oid='private.maaref_ai_rate_limits'::regclass) then
    raise exception 'AI rate-limit storage must have RLS enabled';
  end if;
  if not (select relrowsecurity from pg_class where oid='public.maaref_notification_push_deliveries'::regclass) then
    raise exception 'Push delivery records must have RLS enabled';
  end if;
end;
$$;

select 'Maaref production controls smoke test passed' as result;
