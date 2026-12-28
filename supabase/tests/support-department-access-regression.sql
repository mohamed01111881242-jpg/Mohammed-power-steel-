\set ON_ERROR_STOP on
-- The disposable database is populated only with synthetic users and one synthetic case.
do $$
declare
  v_case uuid := '30000000-0000-4000-8000-000000000001';
  v_count integer;
  v_failed boolean;
  v_before integer;
begin
  set local role authenticated;
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',true);

  select count(*) into v_count from public.support_list_queue(null,null);
  if v_count<>1 then raise exception 'matching active agent should see assigned case'; end if;
  select count(*) into v_count from public.support_get_case_messages(v_case);
  if v_count<>2 then raise exception 'matching active agent should see public and internal messages'; end if;
  select count(*) into v_count from public.support_get_case_context(v_case);
  if v_count<>1 then raise exception 'matching active agent should see linked context'; end if;
  select count(*) into v_count from public.support_get_assignment_history(v_case);
  if v_count<>1 then raise exception 'matching active agent should see assignment history'; end if;
  if not public.support_reply_case(v_case,'Allowed response',null,false) is not null then
    raise exception 'valid agent reply should return a message id';
  end if;
  if not public.support_transfer_case(v_case,'10000000-0000-4000-8000-000000000004','handoff to supervisor') then
    raise exception 'transfer should be allowed to a valid target in ticket department';
  end if;

  -- Restore the case to the original agent; then remove current department membership.
  reset role;
  update public.support_cases set assigned_to='10000000-0000-4000-8000-000000000002',status='assigned'
  where id=v_case;
  update public.platform_admin_staff set support_departments=array['restaurants']
  where user_id='10000000-0000-4000-8000-000000000002';
  set local role authenticated;
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',true);

  v_failed:=false;
  begin perform * from public.support_list_queue(null,null); exception when insufficient_privilege then v_failed:=true; end;
  if not v_failed then raise exception 'stale assignee unexpectedly sees queue'; end if;
  v_failed:=false;
  begin perform * from public.support_get_case_messages(v_case); exception when insufficient_privilege then v_failed:=true; end;
  if not v_failed then raise exception 'stale assignee unexpectedly reads messages'; end if;
  v_failed:=false;
  begin perform * from public.support_get_case_context(v_case); exception when insufficient_privilege then v_failed:=true; end;
  if not v_failed then raise exception 'stale assignee unexpectedly reads linked context'; end if;
  v_failed:=false;
  begin perform * from public.support_get_assignment_history(v_case); exception when insufficient_privilege then v_failed:=true; end;
  if not v_failed then raise exception 'stale assignee unexpectedly reads assignment history'; end if;

  select count(*) into v_before from public.support_case_messages where case_id=v_case;
  v_failed:=false;
  begin perform public.support_reply_case(v_case,'Must be denied',null,false); exception when insufficient_privilege then v_failed:=true; end;
  if not v_failed then raise exception 'stale assignee unexpectedly replied'; end if;
  if (select count(*) from public.support_case_messages where case_id=v_case)<>v_before then
    raise exception 'denied reply wrote a message';
  end if;
  v_failed:=false;
  begin perform public.support_transfer_case(v_case,null,'Must be denied'); exception when insufficient_privilege then v_failed:=true; end;
  if not v_failed then raise exception 'stale assignee unexpectedly transferred/released case'; end if;
  if (select assigned_to from public.support_cases where id=v_case)<>'10000000-0000-4000-8000-000000000002' then
    raise exception 'denied transfer changed assignment';
  end if;

  -- Supervisor retains oversight after department membership is removed.
  reset role;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',true);
  select count(*) into v_count from public.support_list_queue(null,null);
  if v_count<>1 then raise exception 'support manager lost queue-wide oversight'; end if;

  -- Requester retains own-case access and sees no internal notes.
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',true);
  select count(*) into v_count from public.support_get_case_messages(v_case);
  if v_count<>1 then raise exception 'requester should see only public messages'; end if;
  raise notice 'support department access regression checks passed';
end $$;
