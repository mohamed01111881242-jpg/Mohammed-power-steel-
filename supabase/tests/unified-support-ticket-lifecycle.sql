-- Disposable-only end-to-end RPC regression for the unified support ticket lifecycle.
-- Exercises requester, assigned agents, supervisor, transfer, internal notes and closure.
-- Every synthetic row is rolled back; never run against production.
begin;

insert into auth.users (
  id, instance_id, aud, role, email, encrypted_password,
  email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) values
('b2000000-0000-4000-8000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','mohamed01111881242@gmail.com','',now(),'{}','{}',now(),now()),
('b2000000-0000-4000-8000-000000000002','00000000-0000-0000-0000-000000000000','authenticated','authenticated','support-requester@maaref.invalid','',now(),'{}','{}',now(),now()),
('b2000000-0000-4000-8000-000000000003','00000000-0000-0000-0000-000000000000','authenticated','authenticated','support-agent-one@maaref.invalid','',now(),'{}','{}',now(),now()),
('b2000000-0000-4000-8000-000000000004','00000000-0000-0000-0000-000000000000','authenticated','authenticated','support-agent-two@maaref.invalid','',now(),'{}','{}',now(),now()),
('b2000000-0000-4000-8000-000000000005','00000000-0000-0000-0000-000000000000','authenticated','authenticated','support-supervisor@maaref.invalid','',now(),'{}','{}',now(),now())
on conflict (id) do nothing;

insert into public.platform_admins(user_id,note)
values ('b2000000-0000-4000-8000-000000000001','Disposable support lifecycle test');

-- Seed delegated staff as the synthetic platform owner. Keep SQL session role postgres
-- for deterministic department/routing setup; the RPC still checks auth.uid() claims.
select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"b2000000-0000-4000-8000-000000000001","role":"authenticated","email":"mohamed01111881242@gmail.com"}',true);

select public.admin_set_platform_staff('b2000000-0000-4000-8000-000000000003',array['support.read']::text[],true);
select public.admin_set_platform_staff('b2000000-0000-4000-8000-000000000004',array['support.read']::text[],true);
select public.admin_set_platform_staff('b2000000-0000-4000-8000-000000000005',array['support.read','support.manage']::text[],true);
update public.platform_admin_staff set support_departments=array['restaurants']::text[],
  updated_at=case user_id
    when 'b2000000-0000-4000-8000-000000000003' then now()-interval '3 minutes'
    when 'b2000000-0000-4000-8000-000000000004' then now()-interval '2 minutes'
    else now()-interval '1 minute' end
where user_id in (
 'b2000000-0000-4000-8000-000000000003',
 'b2000000-0000-4000-8000-000000000004',
 'b2000000-0000-4000-8000-000000000005'
);

set local role authenticated;
select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"b2000000-0000-4000-8000-000000000002","role":"authenticated","email":"support-requester@maaref.invalid"}',true);

do $ticket_lifecycle$
declare
  v_case uuid;
  v_count integer;
  v_body text;
begin
  -- Requester creates a ticket; least-loaded department-compatible agent gets it.
  v_case := public.create_support_case(
    'restaurant','menu','اختبار دورة تذكرة المطعم',
    'أحتاج مساعدة في تعديل المنيو والفروع.',null,null,'high'
  );
  if v_case is null then raise exception 'TEST_FAILURE: ticket creation returned null'; end if;
  if not exists(select 1 from public.list_my_support_cases() m where m.case_id=v_case) then
    raise exception 'TEST_FAILURE: requester cannot see their own ticket';
  end if;
  raise notice 'PASS: requester created a ticket and can see it';

  -- The assigned agent can read and publicly reply, but transfer is supervisor-only.
  perform set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000003',true);
  perform set_config('request.jwt.claims','{"sub":"b2000000-0000-4000-8000-000000000003","role":"authenticated","email":"support-agent-one@maaref.invalid"}',true);
  select count(*) into v_count from public.support_list_queue(null,'restaurant') q where q.case_id=v_case;
  if v_count<>1 then raise exception 'TEST_FAILURE: routed ticket was not visible to the first assigned agent (count=%)',v_count; end if;
  perform public.support_reply_case(v_case,'رد عام من الموظف الأول',null,false);
  begin
    perform public.support_transfer_case(v_case,'b2000000-0000-4000-8000-000000000004','تحويل إلى الموظف المختص بالمنيو');
    raise exception 'TEST_FAILURE: assigned agent transferred a ticket without supervisor permission';
  exception when insufficient_privilege then
    null;
  end;
  raise notice 'PASS: assigned agent can reply publicly but cannot transfer the ticket';
  
  -- A supervisor performs the transfer to a valid active agent in the same department.
  perform set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000005',true);
  perform set_config('request.jwt.claims','{"sub":"b2000000-0000-4000-8000-000000000005","role":"authenticated","email":"support-supervisor@maaref.invalid"}',true);
  if not public.support_transfer_case(v_case,'b2000000-0000-4000-8000-000000000004','تحويل إلى الموظف المختص بالمنيو') then
    raise exception 'TEST_FAILURE: supervisor could not transfer ticket';
  end if;
  raise notice 'PASS: supervisor transferred the ticket to a valid agent';

  -- After transfer, the previous agent loses both thread and reply access.
  begin
    perform public.support_reply_case(v_case,'محاولة رد من الموظف السابق',null,false);
    raise exception 'TEST_FAILURE: previous agent replied after transfer';
  exception when insufficient_privilege then
    null;
  end;
  begin
    perform count(*) from public.support_get_case_messages(v_case);
    raise exception 'TEST_FAILURE: previous agent read the thread after transfer';
  exception when insufficient_privilege then
    null;
  end;
  select count(*) into v_count from public.support_list_queue(null,'restaurant') q where q.case_id=v_case;
  if v_count<>0 then raise exception 'TEST_FAILURE: previous agent still sees transferred ticket in queue'; end if;
  raise notice 'PASS: previous agent lost ticket access immediately after transfer';

  -- New assigned agent can send a public reply but cannot create internal notes or change status.
  perform set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000004',true);
  perform set_config('request.jwt.claims','{"sub":"b2000000-0000-4000-8000-000000000004","role":"authenticated","email":"support-agent-two@maaref.invalid"}',true);
  perform public.support_reply_case(v_case,'تم استلام طلبك ونعمل عليه',null,false);
  begin
    perform public.support_reply_case(v_case,'ملاحظة داخلية غير مسموحة للموظف',null,true);
    raise exception 'TEST_FAILURE: assigned agent created an internal note';
  exception when insufficient_privilege then
    null;
  end;
  begin
    perform public.support_reply_case(v_case,'محاولة تغيير الحالة', 'closed', false);
    raise exception 'TEST_FAILURE: assigned agent changed ticket status';
  exception when insufficient_privilege then
    null;
  end;
  raise notice 'PASS: newly assigned agent can send public replies only';

  perform set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000002',true);
  perform set_config('request.jwt.claims','{"sub":"b2000000-0000-4000-8000-000000000002","role":"authenticated","email":"support-requester@maaref.invalid"}',true);
  select count(*) into v_count
  from public.support_get_case_messages(v_case) m
  where m.is_internal or m.body='ملاحظة داخلية للفريق';
  if v_count<>0 then raise exception 'TEST_FAILURE: requester can see an internal note'; end if;
  select count(*) into v_count from public.support_get_case_messages(v_case);
  if v_count<>2 then raise exception 'TEST_FAILURE: requester should see only the two public messages (count=%)',v_count; end if;
  begin
    perform public.support_reply_case(v_case,'محاولة إرسال ملاحظة داخلية',null,true);
    raise exception 'TEST_FAILURE: requester was allowed to create an internal note';
  exception when others then
    if sqlerrm='TEST_FAILURE: requester was allowed to create an internal note' then raise; end if;
  end;
  raise notice 'PASS: requester sees public replies only and cannot create internal notes';

  -- Only the supervisor can add an internal note and close the case; requester cannot reopen it.
  perform set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000005',true);
  perform set_config('request.jwt.claims','{"sub":"b2000000-0000-4000-8000-000000000005","role":"authenticated","email":"support-supervisor@maaref.invalid"}',true);
  perform public.support_reply_case(v_case,'ملاحظة داخلية للمشرف',null,true);
  perform public.support_reply_case(v_case,'تم حل المشكلة وإغلاق التذكرة','closed',false);

  perform set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000002',true);
  perform set_config('request.jwt.claims','{"sub":"b2000000-0000-4000-8000-000000000002","role":"authenticated","email":"support-requester@maaref.invalid"}',true);
  begin
    perform public.support_reply_case(v_case,'محاولة رد بعد الإغلاق',null,false);
    raise exception 'TEST_FAILURE: requester replied to a closed ticket';
  exception when others then
    if sqlerrm='TEST_FAILURE: requester replied to a closed ticket' then raise; end if;
  end;

  -- Supervisor can inspect the queue and immutable assignment history.
  perform set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000005',true);
  perform set_config('request.jwt.claims','{"sub":"b2000000-0000-4000-8000-000000000005","role":"authenticated","email":"support-supervisor@maaref.invalid"}',true);
  select count(*) into v_count from public.support_list_queue('closed','restaurant') q where q.case_id=v_case;
  if v_count<>1 then raise exception 'TEST_FAILURE: supervisor cannot see the closed ticket'; end if;
  select count(*) into v_count from public.support_get_assignment_history(v_case) h
  where h.action='reassigned' or h.action='transferred';
  if v_count<2 then raise exception 'TEST_FAILURE: assignment/transfer history is incomplete (count=%)',v_count; end if;
  raise notice 'PASS: closed ticket is visible to supervisor with complete assignment history';
end;
$ticket_lifecycle$;

rollback;
