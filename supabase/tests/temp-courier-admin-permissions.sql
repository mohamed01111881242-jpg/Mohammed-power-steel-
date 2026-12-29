-- Disposable CI contract test for temporary-courier delegated admin RPCs.
-- Verifies exact permission boundaries, hardened execution, and settlement lock order.
do $test$
declare
  v_name text;
  v_oid oid;
  v_def text;
  v_finance_check integer;
  v_settlement_lock integer;
begin
  foreach v_name in array array[
    'admin_list_temp_courier_bookings',
    'admin_list_temp_courier_incidents',
    'admin_resolve_temp_courier_incident'
  ] loop
    select p.oid into v_oid
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname=v_name;

    if v_oid is null then
      raise exception 'TEST_FAILURE: missing RPC %',v_name;
    end if;
    if not (select prosecdef from pg_proc where oid=v_oid) then
      raise exception 'TEST_FAILURE: % must remain SECURITY DEFINER',v_name;
    end if;
    if not coalesce((select proconfig @> array['search_path=""'] from pg_proc where oid=v_oid),false) then
      raise exception 'TEST_FAILURE: % must pin an empty search_path',v_name;
    end if;
    if not has_function_privilege('authenticated',v_oid,'EXECUTE')
       or has_function_privilege('anon',v_oid,'EXECUTE')
       or exists (
         select 1
         from pg_proc p,
              lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) acl
         where p.oid=v_oid and acl.grantee=0 and acl.privilege_type='EXECUTE'
       ) then
      raise exception 'TEST_FAILURE: % ACL must allow authenticated only, never anon/PUBLIC',v_name;
    end if;
    v_def:=pg_get_functiondef(v_oid);
    if position('private.has_platform_permission' in v_def)=0 then
      raise exception 'TEST_FAILURE: % is missing delegated permission authorization',v_name;
    end if;
    if position('mohamed01111881242@gmail.com' in v_def)>0 then
      raise exception 'TEST_FAILURE: % still contains the hard-coded owner email',v_name;
    end if;
  end loop;

  select pg_get_functiondef(p.oid) into v_def
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname='admin_list_temp_courier_bookings';
  if position('private.has_platform_permission(''couriers.read'')' in v_def)=0 then
    raise exception 'TEST_FAILURE: booking list must require couriers.read';
  end if;

  select pg_get_functiondef(p.oid) into v_def
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname='admin_list_temp_courier_incidents';
  if position('private.has_platform_permission(''safety.read'')' in v_def)=0 then
    raise exception 'TEST_FAILURE: incident list must require safety.read';
  end if;

  select pg_get_functiondef(p.oid) into v_def
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname='admin_resolve_temp_courier_incident';
  if position('private.has_platform_permission(''safety.manage'')' in v_def)=0 then
    raise exception 'TEST_FAILURE: incident resolution must require safety.manage';
  end if;
  v_settlement_lock:=position('order by s.id' in v_def);
  v_finance_check:=position('private.has_platform_permission(''finance.manage'')' in v_def);
  if v_settlement_lock=0 or v_finance_check=0 or v_settlement_lock>v_finance_check then
    raise exception 'TEST_FAILURE: settlement rows must be locked in stable order before finance.manage check';
  end if;
  if position('for update' in v_def)=0 then
    raise exception 'TEST_FAILURE: incident resolution lost row locking';
  end if;
  raise notice 'PASS: temporary-courier admin RPC permissions, ACLs, search_path, and finance lock order';
end
$test$;


-- Exercise real delegated staff identity against disposable booking, incident,
-- and settlement rows. The transaction is rolled back at the end.
begin;

insert into auth.users (
  id,instance_id,aud,role,email,encrypted_password,email_confirmed_at,
  raw_app_meta_data,raw_user_meta_data,created_at,updated_at
) values
(
  'c1000000-0000-4000-8000-000000000001',
  '00000000-0000-0000-0000-000000000000',
  'authenticated','authenticated','temp-courier-requester@maaref.invalid',
  '',now(),'{}'::jsonb,'{}'::jsonb,now(),now()
),
(
  'c1000000-0000-4000-8000-000000000002',
  '00000000-0000-0000-0000-000000000000',
  'authenticated','authenticated','temp-courier-safety-agent@maaref.invalid',
  '',now(),'{}'::jsonb,'{}'::jsonb,now(),now()
)
on conflict(id) do nothing;

insert into public.platform_admin_staff(user_id,permissions,is_active,granted_by)
values (
  'c1000000-0000-4000-8000-000000000002',
  array['couriers.read','safety.manage']::text[],
  true,
  'c1000000-0000-4000-8000-000000000002'
);

insert into public.maaref_temp_courier_bookings(
  id,requester_user_id,requester_kind,status,title,work_description,city,area,
  starts_at,ends_at,work_days,hours_per_day,pay_model,offered_amount_egp,
  requester_contact_name,requester_contact_phone,accepted_amount_egp
) values (
  'c2000000-0000-4000-8000-000000000001',
  'c1000000-0000-4000-8000-000000000001',
  'individual','disputed','Disposable permission test booking',
  'Temporary-courier permission test','Cairo','Test area',
  now()+interval '1 day',now()+interval '1 day 1 hour',
  1,1,'fixed_total',100,
  'Test requester','01000000000',100
);

insert into public.maaref_temp_courier_incidents(
  id,booking_id,reported_by,incident_type,description,status,status_before_dispute
) values (
  'c3000000-0000-4000-8000-000000000001',
  'c2000000-0000-4000-8000-000000000001',
  'c1000000-0000-4000-8000-000000000001',
  'payment','Disposable settlement permission test incident',
  'open','active'
);

insert into public.maaref_temp_courier_settlements(
  id,booking_id,payer_user_id,payee_user_id,amount_egp,status
) values (
  'c4000000-0000-4000-8000-000000000001',
  'c2000000-0000-4000-8000-000000000001',
  'c1000000-0000-4000-8000-000000000001',
  'c1000000-0000-4000-8000-000000000002',
  100,'disputed'
);

set local role authenticated;
select set_config('request.jwt.claim.sub','c1000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims',
  '{"sub":"c1000000-0000-4000-8000-000000000002","role":"authenticated","email":"temp-courier-safety-agent@maaref.invalid"}',true);

do $runtime_permission_tests$
declare
  v_incident_status text;
  v_booking_status text;
  v_settlement_status text;
begin
  -- couriers.read alone permits the booking list.
  perform 1 from public.admin_list_temp_courier_bookings();

  -- Missing safety.read must deny incident details.
  begin
    perform 1 from public.admin_list_temp_courier_incidents();
    raise exception 'TEST_FAILURE: safety agent without safety.read saw incident details';
  exception when others then
    if sqlerrm not like 'غير مصرح: صلاحية قراءة اعتراضات المندوب مطلوبة%' then
      raise;
    end if;
  end;

  -- NULL must not fall through to the cancellation branch.
  begin
    perform public.admin_resolve_temp_courier_incident(
      'c3000000-0000-4000-8000-000000000001',
      null,
      'Null decisions must be rejected'
    );
    raise exception 'TEST_FAILURE: NULL decision was accepted';
  exception when others then
    if sqlerrm not like 'قرار المراجعة غير صالح%' then
      raise;
    end if;
  end;

  -- Capture the fixture's actual post-trigger states. Some schema triggers may
  -- normalize incident states during setup, so rollback is checked against the
  -- pre-call state rather than assuming the inserted literal survives unchanged.
  select status into v_incident_status
  from public.maaref_temp_courier_incidents
  where id='c3000000-0000-4000-8000-000000000001';
  select status into v_booking_status
  from public.maaref_temp_courier_bookings
  where id='c2000000-0000-4000-8000-000000000001';
  select status into v_settlement_status
  from public.maaref_temp_courier_settlements
  where id='c4000000-0000-4000-8000-000000000001';

  -- safety.manage can review an incident, but cannot change a disputed settlement
  -- without finance.manage. The entire attempted resolution must roll back.
  begin
    perform public.admin_resolve_temp_courier_incident(
      'c3000000-0000-4000-8000-000000000001',
      'cancel',
      'Expected denial: finance permission is not assigned'
    );
    raise exception 'TEST_FAILURE: safety.manage changed a disputed settlement without finance.manage';
  exception when others then
    if sqlerrm not like 'غير مصرح: يتطلب هذا القرار صلاحية إدارة التسويات المالية%' then
      raise;
    end if;
  end;

  if (select status from public.maaref_temp_courier_incidents
      where id='c3000000-0000-4000-8000-000000000001') is distinct from v_incident_status then
    raise exception 'TEST_FAILURE: denied resolution changed incident state';
  end if;
  if (select status from public.maaref_temp_courier_bookings
      where id='c2000000-0000-4000-8000-000000000001') is distinct from v_booking_status then
    raise exception 'TEST_FAILURE: denied resolution changed booking state';
  end if;
  if (select status from public.maaref_temp_courier_settlements
      where id='c4000000-0000-4000-8000-000000000001') is distinct from v_settlement_status then
    raise exception 'TEST_FAILURE: denied resolution changed settlement state';
  end if;
  raise notice 'PASS: delegated courier read and safety permissions work; finance permission is independently enforced with rollback';
end
$runtime_permission_tests$;

rollback;
