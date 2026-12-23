-- Structural checks for the commercial support desk.
-- Run only on an isolated PostgreSQL database after the full feature-branch migration chain.
do $$
declare
 v_name text;
 v_oid regprocedure;
 v_def text;
 v_functions text[] := array[
  'public.commercial_support_create_case(text,uuid,text,text,text,text)',
  'public.commercial_support_dashboard()',
  'public.commercial_support_my_cases()',
  'public.commercial_support_pending_assist()',
  'public.commercial_support_case_thread(uuid)',
  'public.commercial_support_list_staff(uuid)',
  'public.commercial_support_my_notifications()',
  'public.commercial_support_mark_notification_read(uuid)',
  'public.commercial_support_my_targets()',
  'public.commercial_support_reply_case(uuid,text,boolean)',
  'public.commercial_support_assign_case(uuid,uuid,text)',
  'public.commercial_support_set_case_status(uuid,text,text)',
  'public.commercial_support_request_assist(uuid,text)',
  'public.commercial_support_decide_assist(uuid,boolean)',
  'public.commercial_owner_support_dashboard()',
  'public.commercial_owner_set_support_staff(uuid,smallint,boolean,text,uuid,text[])'
 ];
begin
 foreach v_name in array v_functions loop
  v_oid:=to_regprocedure(v_name);
  if v_oid is null then raise exception 'missing support RPC: %',v_name; end if;
  if not exists(select 1 from pg_proc p where p.oid=v_oid and p.prosecdef and p.proconfig @> array['search_path=""']::text[]) then
   raise exception 'RPC must be SECURITY DEFINER with empty search_path: %',v_name;
  end if;
  if has_function_privilege('anon',v_oid,'EXECUTE') then raise exception 'anon execute not revoked: %',v_name; end if;
  if not has_function_privilege('authenticated',v_oid,'EXECUTE') then raise exception 'authenticated execute missing: %',v_name; end if;
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=v_oid and a.grantee=0 and a.privilege_type='EXECUTE') then
   raise exception 'PUBLIC execute not revoked: %',v_name;
  end if;
 end loop;
 foreach v_name in array array['support_staff','support_cases','support_case_messages','support_case_audit','support_assist_sessions','support_notifications'] loop
  if not exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='commercial' and c.relname=v_name and c.relrowsecurity) then
   raise exception 'RLS missing for commercial.%',v_name;
  end if;
  if has_table_privilege('authenticated','commercial.'||v_name,'SELECT') or has_table_privilege('anon','commercial.'||v_name,'SELECT') then
   raise exception 'direct table SELECT must remain revoked for commercial.%',v_name;
  end if;
 end loop;
 v_oid:=to_regprocedure('public.commercial_support_reply_case(uuid,text,boolean)');
 v_def:=pg_get_functiondef(v_oid);
 if position('internal_note' in v_def)=0 or position('support_level>=2' in v_def)=0 then raise exception 'internal notes must be restricted to level 2/3'; end if;
 v_oid:=to_regprocedure('public.commercial_support_set_case_status(uuid,text,text)');
 v_def:=pg_get_functiondef(v_oid);
 if position('change_status' in v_def)=0 then raise exception 'status changes must require explicit capability'; end if;
 v_oid:=to_regprocedure('public.commercial_support_decide_assist(uuid,boolean)');
 v_def:=pg_get_functiondef(v_oid);
 if position('member_role in (''owner'',''admin'')' in v_def)=0 then raise exception 'assisted access must require company owner/admin consent'; end if;
 v_oid:=to_regprocedure('public.commercial_owner_set_support_staff(uuid,smallint,boolean,text,uuid,text[])');
 v_def:=pg_get_functiondef(v_oid);
 if position('private.is_platform_admin()' in v_def)=0 then raise exception 'only platform owner may manage support staff'; end if;
 if not exists(select 1 from pg_trigger t join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace where n.nspname='commercial' and c.relname='support_case_audit' and t.tgname='commercial_support_audit_immutable' and not t.tgisinternal) then
  raise exception 'append-only support audit trigger missing';
 end if;
end $$;
