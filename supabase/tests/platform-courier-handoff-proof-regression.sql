-- Runtime regression for the platform/direct courier handoff gate.
-- Run only against the disposable maaref_handoff_test database.
do $test$
declare
  v_assignment uuid := '91000000-0000-0000-0000-000000000001';
  v_request uuid := '92000000-0000-0000-0000-000000000001';
  v_courier uuid := '93000000-0000-0000-0000-000000000001';
begin
  insert into public.platform_delivery_assignments(id,delivery_request_id,courier_user_id,status)
  values(v_assignment,v_request,v_courier,'heading_to_customer');

  -- A direct delivered update without proof must fail.
  begin
    update public.platform_delivery_assignments set status='delivered' where id=v_assignment;
    raise exception 'FAIL: direct completion without proof was accepted';
  exception when check_violation then null;
  end;

  -- A proof for another delivery must not authorize this assignment.
  insert into public.delivery_handoff_proofs(
    assignment_source,assignment_id,delivery_request_id,courier_user_id,
    proof_photo_url,signature_text,verified_at
  ) values(
    'platform',v_assignment,'92000000-0000-0000-0000-000000000099',v_courier,
    'private/photo.webp','{"v":1,"s":[[1,2]]}',now()
  );
  insert into public.delivery_handoff_codes(
    assignment_source,assignment_id,delivery_request_id,courier_user_id,used_at
  ) values('platform',v_assignment,v_request,v_courier,now());

  begin
    update public.platform_delivery_assignments set status='delivered' where id=v_assignment;
    raise exception 'FAIL: mismatched proof delivery was accepted';
  exception when check_violation then null;
  end;

  delete from public.delivery_handoff_proofs;
  delete from public.delivery_handoff_codes;

  -- A valid proof without a consumed customer code must still fail.
  insert into public.delivery_handoff_proofs(
    assignment_source,assignment_id,delivery_request_id,courier_user_id,
    proof_photo_url,signature_text,verified_at
  ) values(
    'platform',v_assignment,v_request,v_courier,
    'private/photo.webp','{"v":1,"s":[[1,2]]}',now()
  );
  insert into public.delivery_handoff_codes(
    assignment_source,assignment_id,delivery_request_id,courier_user_id,used_at
  ) values('platform',v_assignment,v_request,v_courier,null);

  begin
    update public.platform_delivery_assignments set status='delivered' where id=v_assignment;
    raise exception 'FAIL: unused customer code was accepted';
  exception when check_violation then null;
  end;

  update public.delivery_handoff_codes set used_at=now()
  where assignment_source='platform' and assignment_id=v_assignment;

  update public.platform_delivery_assignments set status='delivered' where id=v_assignment;
  if (select status from public.platform_delivery_assignments where id=v_assignment)<>'delivered' then
    raise exception 'FAIL: valid proof and consumed code did not permit completion';
  end if;

  -- Repeating the same delivered state is a no-op, not a second completion event.
  update public.platform_delivery_assignments set status='delivered' where id=v_assignment;
end
$test$;

select 'PASS: direct completion blocked; exact proof and consumed customer code required' as result;
