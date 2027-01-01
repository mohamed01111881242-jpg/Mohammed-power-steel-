
create or replace function private.disable_free_courier_when_joining_company()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
 if new.member_role='staff' and exists(select 1 from public.organizations o where o.id=new.organization_id and o.account_type='delivery_company') then
  update public.platform_courier_presence set is_available=false,location_permission='disabled',updated_at=now()
  where user_id=new.user_id;
 end if;
 return new;
end;
$fn$;
drop trigger if exists prevent_dual_courier_modes on public.memberships;
create trigger prevent_dual_courier_modes
after insert or update of member_role,organization_id on public.memberships
for each row execute function private.disable_free_courier_when_joining_company();
