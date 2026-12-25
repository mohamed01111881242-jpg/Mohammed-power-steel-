-- End-to-end support ticket, scoped access, assignment, and audit regression.
-- Runs only after the canonical migration chain in the disposable Supabase PostgreSQL stack.
\set ON_ERROR_STOP on

create or replace function pg_temp.assert_support_test(p_ok boolean,p_message text)
returns void language plpgsql as $$
begin
  if not coalesce(p_ok,false) then
    raise exception 'Support regression failed: %',p_message;
  end if;
end;
$$;

insert into auth.users(
  id,aud,role,email,encrypted_password,email_confirmed_at,
  raw_app_meta_data,raw_user_meta_data,created_at,updated_at
) values
 ('90000000-0000-4000-8000-000000000001','authenticated','authenticated','support-requester@maaref.invalid','',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
 ('90000000-0000-4000-8000-000000000002','authenticated','authenticated','support-agent-one@maaref.invalid','',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
 ('90000000-0000-4000-8000-000000000003','authenticated','authenticated','support-agent-two@maaref.invalid','',now(),'{}'::jsonb,'{}'::jsonb,now(),now())
on conflict (id) do nothing;

select set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000001',false);
select set_config('request.jwt.claims','{"role":"authenticated"}',false);
set role authenticated;

select public.create_support_case(
 'customer','order','Fixture delivery issue','Please check this disposable support request.',
 'order',null,'high'
) as support_case_id \gset
select set_config('test.support_case_id', :'support_case_id', false);

select pg_temp.assert_support_test(
  exists(select 1 from public.list_my_support_cases() where case_id=:'support_case_id'::uuid and subject='Fixture delivery issue'),
  'requester can create and list their own case'
);
select pg_temp.assert_support_test(
  (select count(*)=1 from public.support_get_case_messages(:'support_case_id'::uuid)),
  'requester can read the initial public message'
);

-- Requesters cannot create internal notes.
do $requester_internal_note$
begin
  begin
    perform public.support_reply_case(
      current_setting('test.support_case_id')::uuid,'forbidden internal note',null,true
    );
    raise exception 'requester unexpectedly created an internal note';
  exception when others then
    if sqlerrm not like '%Requesters cannot send internal notes%' then raise; end if;
  end;
end
$requester_internal_note$;

reset role;
-- Insert the agent fixtures only after case creation, so the case starts unassigned.
insert into public.platform_admin_staff(user_id,permissions,is_active,granted_by)
values
 ('90000000-0000-4000-8000-000000000002',array['support.read','support.manage']::text[],true,'90000000-0000-4000-8000-000000000001'),
 ('90000000-0000-4000-8000-000000000003',array['support.read']::text[],true,'90000000-0000-4000-8000-000000000001')
on conflict (user_id) do update
set permissions=excluded.permissions,is_active=true,updated_at=now();

select set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000002',false);
set role authenticated;

select pg_temp.assert_support_test(
  (select count(*)=1 from public.support_list_queue(null,'customer') where case_id=:'support_case_id'::uuid),
  'support manager can see the unassigned queue'
);
select pg_temp.assert_support_test(
  public.support_claim_case(:'support_case_id'::uuid),
  'first agent can claim the case'
);
select public.support_reply_case(
  :'support_case_id'::uuid,'Internal triage note','in_progress',true
) as internal_message_id \gset
select pg_temp.assert_support_test(
  (select count(*)=1 from public.support_get_case_messages(:'support_case_id'::uuid) where is_internal),
  'assigned agent can read their internal note'
);
select pg_temp.assert_support_test(
  public.support_transfer_case(:'support_case_id'::uuid,'90000000-0000-4000-8000-000000000003','handover for second-line review'),
  'assigned agent can transfer to another active support agent'
);

reset role;
select pg_temp.assert_support_test(
  (select count(*)=2 from public.support_case_assignment_history where case_id=:'support_case_id'::uuid),
  'claim and transfer both append assignment audit history'
);
select pg_temp.assert_support_test(
  exists(select 1 from public.support_case_assignment_history
    where case_id=:'support_case_id'::uuid and action='claimed'
      and actor_user_id='90000000-0000-4000-8000-000000000002'),
  'claim audit records the correct actor'
);
select pg_temp.assert_support_test(
  exists(select 1 from public.support_case_assignment_history
    where case_id=:'support_case_id'::uuid and action='transferred'
      and from_user_id='90000000-0000-4000-8000-000000000002'
      and to_user_id='90000000-0000-4000-8000-000000000003'),
  'transfer audit records source and destination agents'
);

select set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000003',false);
set role authenticated;
select pg_temp.assert_support_test(
  (select count(*)=1 from public.support_list_queue(null,'customer') where case_id=:'support_case_id'::uuid),
  'transferred case is visible to the new assigned agent'
);
select public.support_reply_case(
  :'support_case_id'::uuid,'The issue has been reviewed and resolved.','resolved',false
);

reset role;
select set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000001',false);
set role authenticated;
select pg_temp.assert_support_test(
  (select status='resolved' from public.list_my_support_cases() where case_id=:'support_case_id'::uuid),
  'requester sees the resolved state'
);
select pg_temp.assert_support_test(
  (select count(*)=2 from public.support_get_case_messages(:'support_case_id'::uuid) where not is_internal),
  'requester sees public messages but not the internal note'
);
select pg_temp.assert_support_test(
  (select count(*)=0 from public.support_get_case_messages(:'support_case_id'::uuid) where is_internal),
  'internal triage note is hidden from requester'
);

do $closed_case$
begin
  begin
    perform public.support_reply_case(current_setting('test.support_case_id')::uuid,'late reply',null,false);
    raise exception 'requester unexpectedly replied to a resolved case';
  exception when others then
    if sqlerrm not like '%This case is closed%' then raise; end if;
  end;
end
$closed_case$;

reset role;
select pg_temp.assert_support_test(
  not has_table_privilege('authenticated','public.support_cases','SELECT')
  and not has_table_privilege('authenticated','public.support_case_messages','SELECT')
  and not has_table_privilege('anon','public.support_cases','SELECT'),
  'support records are not directly readable through table grants'
);
select pg_temp.assert_support_test(
  has_function_privilege('authenticated','public.create_support_case(text,text,text,text,text,uuid,text)','EXECUTE')
  and not has_function_privilege('anon','public.create_support_case(text,text,text,text,text,uuid,text)','EXECUTE'),
  'support case creation RPC is authenticated-only'
);
select pg_temp.assert_support_test(
  exists(select 1 from pg_policies where schemaname='public' and tablename='platform_admin_audit_log'
    and policyname='platform_admin_audit_read' and qual like '%is_platform_admin%'),
  'platform admin audit log remains owner-scoped'
);
select pg_temp.assert_support_test(
  not has_table_privilege('authenticated','public.platform_admin_audit_log','INSERT')
  and not has_table_privilege('anon','public.platform_admin_audit_log','SELECT'),
  'platform admin audit log denies direct API-role writes and anonymous reads'
);

\echo SUPPORT_TICKET_ASSIGNMENT_PRIVACY_AND_AUDIT_REGRESSION=PASS
