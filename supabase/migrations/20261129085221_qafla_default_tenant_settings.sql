
create or replace function private.qafla_add_owner_membership()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  insert into qafla.tenant_members(tenant_id,user_id,member_role,status)
  values (new.id,new.created_by,'owner','active')
  on conflict (tenant_id,user_id) do nothing;

  insert into qafla.tenant_settings(tenant_id)
  values (new.id)
  on conflict (tenant_id) do nothing;

  return new;
end;
$$;
