\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email) values
 ('a2400000-0000-4000-8000-000000000001','marsool-no-support-payable@example.invalid')
on conflict(id) do nothing;
set local role authenticated;
select set_config('request.jwt.claim.sub','a2400000-0000-4000-8000-000000000001',true);
do $test$
begin
 begin
  perform public.marsool_support_approve_partner_payable('a2400000-0000-4000-8000-000000000099');
  raise exception 'Unprivileged user unexpectedly approved a payable';
 exception when insufficient_privilege then null;
 end;
 begin
  perform public.marsool_support_get_partner_payable_status('a2400000-0000-4000-8000-000000000099');
  raise exception 'Unprivileged user unexpectedly inspected a payable';
 exception when insufficient_privilege then null;
 end;
end
$test$;
rollback;
