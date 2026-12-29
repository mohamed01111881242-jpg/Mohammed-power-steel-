\set ON_ERROR_STOP on

-- Phase 1: matching active agent can work normally.
SET ROLE authenticated;
DO $$
declare
  v_case uuid := '30000000-0000-4000-8000-000000000001';
  v_count integer;
  v_failed boolean;
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
  select count(*) into v_count from public.support_list_queue(null,null);
  if v_count<>1 then raise exception 'matching active agent should see assigned case'; end if;
  select count(*) into v_count from public.support_get_case_messages(v_case);
  if v_count<>1 then raise exception 'matching agent should see public messages only'; end if;
  select count(*) into v_count from public.support_get_case_context(v_case);
  if v_count<>1 then raise exception 'matching active agent should see linked context'; end if;
  select count(*) into v_count from public.support_get_assignment_history(v_case);
  if v_count<>1 then raise exception 'matching active agent should see assignment history'; end if;
  if public.support_reply_case(v_case,'Allowed response',null,false) is null then
    raise exception 'valid agent reply should return a message id';
  end if;
  v_failed:=false;
  begin
    perform public.support_transfer_case(v_case,'10000000-0000-4000-8000-000000000004','agent transfer must be denied');
  exception when insufficient_privilege then v_failed:=true;
  end;
  if not v_failed then raise exception 'regular agent unexpectedly transferred a case'; end if;
end $$;
RESET ROLE;

-- Simulate removal from the department while the old assignment remains.
UPDATE public.support_cases
SET assigned_to='10000000-0000-4000-8000-000000000002', status='assigned'
WHERE id='30000000-0000-4000-8000-000000000001';
UPDATE public.platform_admin_staff
SET support_departments=array['restaurants']
WHERE user_id='10000000-0000-4000-8000-000000000002';

-- Phase 2: stale assignee must lose every case-specific access path.
SET ROLE authenticated;
DO $$
declare
  v_case uuid := '30000000-0000-4000-8000-000000000001';
  v_count integer;
  v_failed boolean;
  v_before integer;
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);

  select count(*) into v_count from public.support_list_queue(null,null);
  if v_count<>0 then raise exception 'stale assignee unexpectedly sees queue row'; end if;

  v_failed:=false;
  begin perform * from public.support_get_case_messages(v_case); exception when insufficient_privilege then v_failed:=true; end;
  if not v_failed then raise exception 'stale assignee unexpectedly reads messages'; end if;
  v_failed:=false;
  begin perform * from public.support_get_case_context(v_case); exception when insufficient_privilege then v_failed:=true; end;
  if not v_failed then raise exception 'stale assignee unexpectedly reads linked context'; end if;
  v_failed:=false;
  begin perform * from public.support_get_assignment_history(v_case); exception when insufficient_privilege then v_failed:=true; end;
  if not v_failed then raise exception 'stale assignee unexpectedly reads assignment history'; end if;

  select private.test_message_count(v_case) into v_before;
  v_failed:=false;
  begin perform public.support_reply_case(v_case,'Must be denied',null,false); exception when insufficient_privilege then v_failed:=true; end;
  if not v_failed then raise exception 'stale assignee unexpectedly replied'; end if;
  if private.test_message_count(v_case)<>v_before then
    raise exception 'denied reply wrote a message';
  end if;

  v_failed:=false;
  begin perform public.support_transfer_case(v_case,null,'Must be denied'); exception when insufficient_privilege then v_failed:=true; end;
  if not v_failed then raise exception 'stale assignee unexpectedly transferred/released case'; end if;
end $$;
RESET ROLE;

-- Phase 3: inactive, revoked-permission, wrong-department and broad-department cases.
UPDATE public.support_cases
SET assigned_to='10000000-0000-4000-8000-000000000002', status='assigned', department='transport'
WHERE id='30000000-0000-4000-8000-000000000001';

-- Inactive staff must not retain access even if still assigned.
UPDATE public.platform_admin_staff
SET is_active=false, permissions=array['support.read'], support_departments=array['transport']
WHERE user_id='10000000-0000-4000-8000-000000000002';
SET ROLE authenticated;
DO $rbac$
declare v_case uuid := '30000000-0000-4000-8000-000000000001'; v_count integer; v_denied boolean;
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
  v_denied:=false;
  begin perform * from public.support_list_queue(null,null); exception when insufficient_privilege then v_denied:=true; end;
  if not v_denied then raise exception 'inactive agent unexpectedly accesses support queue'; end if;
  v_denied:=false;
  begin perform * from public.support_get_case_messages(v_case); exception when insufficient_privilege then v_denied:=true; end;
  if not v_denied then raise exception 'inactive agent unexpectedly reads messages'; end if;
end $rbac$;
RESET ROLE;

-- Removing support.read must revoke access independently of department membership.
UPDATE public.platform_admin_staff
SET is_active=true, permissions=array[]::text[], support_departments=array['transport']
WHERE user_id='10000000-0000-4000-8000-000000000002';
SET ROLE authenticated;
DO $rbac$
declare v_case uuid := '30000000-0000-4000-8000-000000000001'; v_count integer; v_denied boolean;
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
  v_denied:=false;
  begin perform * from public.support_list_queue(null,null); exception when insufficient_privilege then v_denied:=true; end;
  if not v_denied then raise exception 'agent without support.read unexpectedly accesses support queue'; end if;
  v_denied:=false;
  begin perform * from public.support_get_case_context(v_case); exception when insufficient_privilege then v_denied:=true; end;
  if not v_denied then raise exception 'agent without support.read unexpectedly reads context'; end if;
end $rbac$;
RESET ROLE;

-- Wrong department is denied; all/general department membership follows routing rules.
UPDATE public.platform_admin_staff
SET permissions=array['support.read'], support_departments=array['restaurants']
WHERE user_id='10000000-0000-4000-8000-000000000002';
SET ROLE authenticated;
DO $rbac$
declare v_count integer; v_denied boolean; v_case uuid := '30000000-0000-4000-8000-000000000001';
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
  select count(*) into v_count from public.support_list_queue(null,null);
  if v_count<>0 then raise exception 'wrong-department agent unexpectedly sees queue'; end if;
  v_denied:=false;
  begin perform * from public.support_get_case_context(v_case); exception when insufficient_privilege then v_denied:=true; end;
  if not v_denied then raise exception 'wrong-department agent unexpectedly reads context'; end if;
end $rbac$;
RESET ROLE;

UPDATE public.platform_admin_staff
SET support_departments=array['all']
WHERE user_id='10000000-0000-4000-8000-000000000002';
SET ROLE authenticated;
DO $rbac$
declare v_count integer;
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
  select count(*) into v_count from public.support_list_queue(null,null);
  if v_count<>1 then raise exception 'all-departments agent should see assigned case'; end if;
end $rbac$;
RESET ROLE;

UPDATE public.support_cases SET department='general' WHERE id='30000000-0000-4000-8000-000000000001';
UPDATE public.platform_admin_staff
SET support_departments=array['general']
WHERE user_id='10000000-0000-4000-8000-000000000002';
SET ROLE authenticated;
DO $rbac$
declare v_count integer;
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
  select count(*) into v_count from public.support_list_queue(null,null);
  if v_count<>1 then raise exception 'general agent should see general-department case'; end if;
end $rbac$;
RESET ROLE;

-- "general" is an explicit routing fallback and therefore can cover transport cases too.
UPDATE public.support_cases SET department='transport' WHERE id='30000000-0000-4000-8000-000000000001';
SET ROLE authenticated;
DO $rbac$
declare v_count integer;
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
  select count(*) into v_count from public.support_list_queue(null,null);
  if v_count<>1 then raise exception 'general fallback agent should see transport case per existing routing rules'; end if;
  perform 1 from public.support_get_case_context('30000000-0000-4000-8000-000000000001');
END $rbac$;
RESET ROLE;

-- A target agent from a different department must never receive the case.
UPDATE public.support_cases SET department='transport' WHERE id='30000000-0000-4000-8000-000000000001';
UPDATE public.platform_admin_staff SET support_departments=array['transport']
WHERE user_id='10000000-0000-4000-8000-000000000002';
UPDATE public.platform_admin_staff SET support_departments=array['restaurants']
WHERE user_id='10000000-0000-4000-8000-000000000004';
SET ROLE authenticated;
DO $rbac$
declare v_case uuid := '30000000-0000-4000-8000-000000000001'; v_denied boolean;
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',false);
  v_denied:=false;
  begin
    perform public.support_transfer_case(v_case,'10000000-0000-4000-8000-000000000004','Wrong department target');
  exception when raise_exception or insufficient_privilege then v_denied:=true;
  end;
  if not v_denied then raise exception 'transfer to wrong-department target unexpectedly succeeded'; end if;
end $rbac$;
RESET ROLE;

-- Invalid transfer targets: inactive staff and staff without support.read must be rejected.
-- The current assignee remains a valid transport agent throughout these checks.
UPDATE public.platform_admin_staff
SET is_active=false, permissions=array['support.read'], support_departments=array['transport']
WHERE user_id='10000000-0000-4000-8000-000000000004';
SET ROLE authenticated;
DO $rbac$
declare v_case uuid := '30000000-0000-4000-8000-000000000001'; v_denied boolean;
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',false);
  v_denied:=false;
  begin
    perform public.support_transfer_case(v_case,'10000000-0000-4000-8000-000000000004','Inactive target must fail');
  exception when raise_exception or insufficient_privilege then v_denied:=true;
  end;
  if not v_denied then raise exception 'transfer to inactive target unexpectedly succeeded'; end if;
end $rbac$;
RESET ROLE;

UPDATE public.platform_admin_staff
SET is_active=true, permissions=array[]::text[], support_departments=array['transport']
WHERE user_id='10000000-0000-4000-8000-000000000004';
SET ROLE authenticated;
DO $rbac$
declare v_case uuid := '30000000-0000-4000-8000-000000000001'; v_denied boolean;
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',false);
  v_denied:=false;
  begin
    perform public.support_transfer_case(v_case,'10000000-0000-4000-8000-000000000004','Missing permission must fail');
  exception when raise_exception or insufficient_privilege then v_denied:=true;
  end;
  if not v_denied then raise exception 'transfer to target without support.read unexpectedly succeeded'; end if;
end $rbac$;
RESET ROLE;

-- Restore the synthetic target for any later fixture phases.
UPDATE public.platform_admin_staff
SET is_active=true, permissions=array['support.read'], support_departments=array['transport']
WHERE user_id='10000000-0000-4000-8000-000000000004';

-- Claiming unassigned tickets is intentionally supervisor-only in the support console.
UPDATE public.support_cases
SET assigned_to=null, assigned_at=null, status='open'
WHERE id='30000000-0000-4000-8000-000000000001';
SET ROLE authenticated;
DO $rbac$
declare v_case uuid := '30000000-0000-4000-8000-000000000001'; v_denied boolean;
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
  v_denied:=false;
  begin
    perform public.support_claim_case(v_case);
  exception when insufficient_privilege then v_denied:=true;
  end;
  if not v_denied then raise exception 'regular support agent unexpectedly claimed an unassigned case'; end if;
end $rbac$;
RESET ROLE;

SET ROLE authenticated;
DO $rbac$
declare v_case uuid := '30000000-0000-4000-8000-000000000001'; v_claimed boolean;
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',false);
  v_claimed:=public.support_claim_case(v_case);
  if not v_claimed then raise exception 'support manager should be able to claim an unassigned case'; end if;
end $rbac$;
RESET ROLE;

-- Assigned regular agents may only send public replies without changing status.
UPDATE public.support_cases SET assigned_to='10000000-0000-4000-8000-000000000002', status='assigned'
WHERE id='30000000-0000-4000-8000-000000000001';
UPDATE public.platform_admin_staff SET is_active=true, permissions=array['support.read'], support_departments=array['transport']
WHERE user_id='10000000-0000-4000-8000-000000000002';
SET ROLE authenticated;
DO $rbac$
declare v_case uuid := '30000000-0000-4000-8000-000000000001'; v_denied boolean; v_before integer;
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
  select private.test_message_count(v_case) into v_before;
  v_denied:=false;
  begin perform public.support_reply_case(v_case,'Internal note denied',null,true); exception when insufficient_privilege then v_denied:=true; end;
  if not v_denied then raise exception 'regular agent unexpectedly added internal note'; end if;
  if private.test_message_count(v_case)<>v_before then raise exception 'denied internal note inserted a message'; end if;
  v_denied:=false;
  begin perform public.support_reply_case(v_case,'Status change denied','resolved',false); exception when insufficient_privilege then v_denied:=true; end;
  if not v_denied then raise exception 'regular agent unexpectedly changed case status'; end if;
  if private.test_message_count(v_case)<>v_before then raise exception 'denied status change inserted a message'; end if;
  declare v_status_before text; v_status_after text;
  begin
    select private.test_case_status(v_case) into v_status_before;
    if public.support_reply_case(v_case,'Public reply allowed',null,false) is null then raise exception 'regular public reply should succeed'; end if;
    select private.test_case_status(v_case) into v_status_after;
    if v_status_after is distinct from v_status_before then raise exception 'agent public reply unexpectedly changed case status'; end if;
  end;
end $rbac$;
RESET ROLE;

-- Phase 4: manager retains oversight; requester retains public-only access.
SET ROLE authenticated;
DO $rbac$
declare
  v_case uuid := '30000000-0000-4000-8000-000000000001';
  v_count integer;
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',false);
  select count(*) into v_count from public.support_list_queue(null,null);
  if v_count<>1 then raise exception 'support manager lost queue-wide oversight'; end if;
  if public.support_reply_case(v_case,'Supervisor internal note',null,true) is null then
    raise exception 'supervisor should be able to add internal notes';
  end if;
  if not exists(select 1 from public.support_get_case_messages(v_case) where body='Supervisor internal note' and is_internal) then
    raise exception 'supervisor should be able to read internal notes';
  end if;

  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
  select count(*) into v_count from public.support_get_case_messages(v_case);
  if v_count<>3 then raise exception 'requester should see all three public messages and no internal notes'; end if;
  if exists (
    select 1 from public.support_get_case_messages(v_case) where is_internal
  ) then raise exception 'requester unexpectedly saw an internal note'; end if;
  declare v_requester_status_before text; v_requester_status_after text;
  begin
    select private.test_case_status(v_case) into v_requester_status_before;
    if public.support_reply_case(v_case,'Requester public follow-up',null,false) is null then
      raise exception 'requester should be able to send a public follow-up';
    end if;
    select private.test_case_status(v_case) into v_requester_status_after;
    if v_requester_status_after is distinct from v_requester_status_before then
      raise exception 'requester public reply unexpectedly changed case status';
    end if;
  end;

  -- Requesters may add public replies, but cannot set staff-controlled case states.
  declare
    v_denied boolean := false;
    v_before integer;
    v_after integer;
  begin
    select private.test_message_count(v_case) into v_before;
    begin
      perform public.support_reply_case(v_case,'Requester must not resolve case','resolved',false);
    exception when insufficient_privilege then
      v_denied := true;
    end;
    if not v_denied then raise exception 'requester unexpectedly changed case status'; end if;
    select private.test_message_count(v_case) into v_after;
    if v_after <> v_before then raise exception 'denied requester status change inserted a message'; end if;
  end;
  declare
    v_denied_open boolean := false;
    v_before_open integer;
  begin
    select private.test_message_count(v_case) into v_before_open;
    begin
      perform public.support_reply_case(v_case,'Requester must not reopen/change status','open',false);
    exception when insufficient_privilege then
      v_denied_open := true;
    end;
    if not v_denied_open then raise exception 'requester unexpectedly set status to open'; end if;
    if private.test_message_count(v_case) <> v_before_open then raise exception 'denied requester open-status change inserted a message'; end if;
  end;
end $rbac$;
RESET ROLE;


-- Owner staff permissions and support departments are saved atomically.
SET ROLE authenticated;
DO $atomic$
declare v_state jsonb; v_denied boolean := false;
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',false);
  v_denied:=false;
  begin
    perform public.admin_set_platform_staff_with_departments(
      '10000000-0000-4000-8000-000000000002',
      array['support.read'], true, array['transport']
    );
  exception when insufficient_privilege then v_denied:=true;
  end;
  if not v_denied then raise exception 'support manager without platform-owner role unexpectedly changed staff permissions'; end if;

  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000005',false);
  perform public.admin_set_platform_staff_with_departments(
    '10000000-0000-4000-8000-000000000002',
    array['support.read'], true, array['transport']
  );
  v_state:=private.test_staff_state('10000000-0000-4000-8000-000000000002');
  if not (v_state @> '{"permissions":["support.read"],"is_active":true,"departments":["transport"]}'::jsonb) then
    raise exception 'atomic owner staff update did not persist the selected permission and department';
  end if;

  v_denied:=false;
  begin
    perform public.admin_set_platform_staff_with_departments(
      '10000000-0000-4000-8000-000000000002',
      array['support.read'], true, array['not-a-department']
    );
  exception when sqlstate '22023' then v_denied:=true;
  end;
  if not v_denied then raise exception 'invalid support department was unexpectedly accepted'; end if;
  v_state:=private.test_staff_state('10000000-0000-4000-8000-000000000002');
  if not (v_state @> '{"permissions":["support.read"],"is_active":true,"departments":["transport"]}'::jsonb) then
    raise exception 'failed atomic staff update partially changed the existing permissions or departments';
  end if;

  perform public.admin_set_platform_staff_with_departments(
    '10000000-0000-4000-8000-000000000002',
    array['finance.manage'], true, array[]::text[]
  );
  v_state:=private.test_staff_state('10000000-0000-4000-8000-000000000002');
  if not (v_state @> '{"permissions":["finance.manage"],"is_active":true,"departments":[]}'::jsonb) then
    raise exception 'removing support.read should clear old support department scopes';
  end if;
end $atomic$;
RESET ROLE;

-- Restore the ordinary agent fixture for the following department and privacy assertions.
UPDATE public.platform_admin_staff
SET permissions=array['support.read'], is_active=true, support_departments=array['transport']
WHERE user_id='10000000-0000-4000-8000-000000000002';

\echo 'Support department access regression checks passed.'


-- Staff directory must not disclose email addresses to support agents.
SET ROLE authenticated;
DO $privacy$
declare v_count integer; v_email_count integer;
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
  select count(*), count(email) into v_count, v_email_count
  from public.support_list_agents();
  if v_count < 1 then raise exception 'support agent directory should include active staff'; end if;
  if v_email_count <> 0 then raise exception 'support agent directory unexpectedly exposed staff email'; end if;
end $privacy$;
RESET ROLE;

-- Restore an ordinary assigned agent as the actor after the manager-claim regression.
-- The owner handoff test must exercise a valid transfer initiator, not a stale/unassigned actor.
UPDATE public.support_cases
SET assigned_to='10000000-0000-4000-8000-000000000002', status='assigned', department='transport'
WHERE id='30000000-0000-4000-8000-000000000001';

-- Preserve the platform-owner support exception without exposing owner email.
SET ROLE authenticated;
DO $owner$
declare
  v_case uuid := '30000000-0000-4000-8000-000000000001';
  v_owner uuid := '10000000-0000-4000-8000-000000000005';
  v_found boolean;
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',false);
  select exists(
    select 1 from public.support_list_agents()
    where user_id=v_owner and is_supervisor and departments @> array['all']::text[]
      and email is null
  ) into v_found;
  if not v_found then raise exception 'platform owner should remain listed as supervisor without email'; end if;
  if not public.support_transfer_case(v_case,v_owner,'Owner handoff regression') then
    raise exception 'platform owner should remain a valid support transfer target';
  end if;
end
$owner$;
RESET ROLE;


-- A finance-only staff account must not inherit support access from unrelated privileges.
UPDATE public.platform_admin_staff
SET permissions=array['finance.manage'], is_active=true, support_departments=array[]::text[]
WHERE user_id='10000000-0000-4000-8000-000000000004';

SET ROLE authenticated;
DO $finance_only$
declare
  v_case uuid := '30000000-0000-4000-8000-000000000001';
  v_denied boolean;
  v_before integer;
  v_after integer;
  v_status text;
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000004',false);

  v_denied := false;
  begin
    perform * from public.support_list_queue(null,null);
  exception when insufficient_privilege then v_denied := true;
  end;
  if not v_denied then raise exception 'finance.manage-only staff unexpectedly read the support queue'; end if;

  v_denied := false;
  begin
    perform * from public.support_get_case_messages(v_case);
  exception when insufficient_privilege then v_denied := true;
  end;
  if not v_denied then raise exception 'finance.manage-only staff unexpectedly read support messages'; end if;

  select private.test_message_count(v_case), private.test_case_status(v_case)
    into v_before, v_status;

  v_denied := false;
  begin
    perform public.support_reply_case(v_case,'Finance-only access must not reply','in_progress',false);
  exception when insufficient_privilege then v_denied := true;
  end;
  if not v_denied then raise exception 'finance.manage-only staff unexpectedly replied or changed ticket status'; end if;

  v_denied := false;
  begin
    perform public.support_claim_case(v_case);
  exception when insufficient_privilege then v_denied := true;
  end;
  if not v_denied then raise exception 'finance.manage-only staff unexpectedly claimed a support case'; end if;

  v_denied := false;
  begin
    perform public.support_transfer_case(v_case,null,'Finance-only user must not release support case');
  exception when insufficient_privilege then v_denied := true;
  end;
  if not v_denied then raise exception 'finance.manage-only staff unexpectedly released a support case'; end if;

  select private.test_message_count(v_case) into v_after;
  if v_after <> v_before then raise exception 'denied finance-only reply inserted a message'; end if;
  if private.test_case_status(v_case) <> v_status then raise exception 'denied finance-only reply changed ticket status'; end if;
end
$finance_only$;
RESET ROLE;

\echo 'Finance-only/support isolation regression checks passed.'
