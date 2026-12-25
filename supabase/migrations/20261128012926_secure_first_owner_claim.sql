
create table if not exists private.platform_admin_bootstrap (
  id boolean primary key default true check (id = true),
  token_hash text not null,
  expires_at timestamptz not null,
  used_at timestamptz
);
alter table private.platform_admin_bootstrap enable row level security;
revoke all on private.platform_admin_bootstrap from public, anon, authenticated;
insert into private.platform_admin_bootstrap(id,token_hash,expires_at,used_at)
values (true,'5f5d3bf4ec596afa087d3acb0b01d12e318c95de2bcaf78b112c061a73c5b624',now()+interval '7 days',null)
on conflict (id) do update set token_hash=excluded.token_hash,expires_at=excluded.expires_at,used_at=null;
create or replace function public.claim_platform_admin(p_code text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_hash text;
  v_expires timestamptz;
  v_used timestamptz;
begin
  if (select auth.uid()) is null then
    raise exception 'Sign in before claiming platform ownership';
  end if;
  if exists(select 1 from public.platform_admins) then
    raise exception 'Platform owner has already been claimed';
  end if;
  select token_hash,expires_at,used_at into v_hash,v_expires,v_used
  from private.platform_admin_bootstrap where id=true for update;
  if v_hash is null or v_used is not null or v_expires < now() then
    raise exception 'Owner claim code is invalid, expired, or already used';
  end if;
  if encode(extensions.digest(coalesce(p_code,''),'sha256'),'hex') <> v_hash then
    raise exception 'Owner claim code is incorrect';
  end if;
  insert into public.platform_admins(user_id,note)
  values ((select auth.uid()),'Initial platform owner claimed through one-time setup');
  update private.platform_admin_bootstrap set used_at=now() where id=true;
  return true;
end;
$function$;
revoke all on function public.claim_platform_admin(text) from public, anon;
grant execute on function public.claim_platform_admin(text) to authenticated;
