-- Admin-controlled Marsool commission policy and immutable per-quote settlement snapshot.
-- No default percentage is inserted: quoting remains closed until administration activates a rate.

create table public.marsool_commission_policies (
  id uuid primary key default gen_random_uuid(),
  policy_name text not null,
  policy_version integer not null check (policy_version > 0),
  commission_rate_percent numeric(7,4) not null
    check (commission_rate_percent >= 0 and commission_rate_percent <= 100),
  currency_code text not null default 'EGP' check (currency_code='EGP'),
  is_active boolean not null default false,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  unique(policy_name,policy_version)
);
create unique index marsool_one_active_commission_policy
  on public.marsool_commission_policies ((is_active))
  where is_active;
alter table public.marsool_commission_policies enable row level security;
revoke all on public.marsool_commission_policies from anon,authenticated;

alter table public.marsool_delivery_quote_events
  add column commission_policy_id uuid references public.marsool_commission_policies(id) on delete restrict,
  add column commission_rate_percent numeric(7,4),
  add column commission_amount numeric(12,2),
  add column courier_net_amount numeric(12,2);
alter table public.marsool_delivery_requests
  add column commission_policy_id uuid references public.marsool_commission_policies(id) on delete restrict,
  add column commission_rate_percent numeric(7,4),
  add column commission_amount numeric(12,2),
  add column courier_net_amount numeric(12,2);

create or replace function private.guard_marsool_commission_policy_terms()
returns trigger language plpgsql set search_path=''
as $function$
begin
 if tg_op='DELETE' then
  raise exception 'Commission policy versions cannot be deleted';
 end if;
 if new.id is distinct from old.id
   or new.policy_name is distinct from old.policy_name
   or new.policy_version is distinct from old.policy_version
   or new.commission_rate_percent is distinct from old.commission_rate_percent
   or new.currency_code is distinct from old.currency_code
   or new.created_by is distinct from old.created_by
   or new.created_at is distinct from old.created_at then
  raise exception 'Commission policy terms are immutable; create a new version';
 end if;
 return new;
end;
$function$;
revoke all on function private.guard_marsool_commission_policy_terms() from public,anon,authenticated;
create trigger marsool_commission_policy_terms_immutable
before update or delete on public.marsool_commission_policies
for each row execute function private.guard_marsool_commission_policy_terms();

create or replace function public.marsool_admin_create_commission_policy(
 p_policy_name text,p_policy_version integer,p_commission_rate_percent numeric
) returns uuid
language plpgsql security definer set search_path=''
as $function$
declare v_id uuid;
begin
 if (select auth.uid()) is null or not private.is_platform_admin() then
  raise exception 'Platform administrator permission required' using errcode='42501';
 end if;
 if char_length(trim(coalesce(p_policy_name,''))) not between 3 and 100
   or p_policy_version is null or p_policy_version<1
   or p_commission_rate_percent is null
   or p_commission_rate_percent<0 or p_commission_rate_percent>100 then
  raise exception 'A policy name, positive version and commission percentage from 0 to 100 are required' using errcode='22023';
 end if;
 insert into public.marsool_commission_policies(
  policy_name,policy_version,commission_rate_percent,created_by
 ) values(trim(p_policy_name),p_policy_version,p_commission_rate_percent,(select auth.uid()))
 returning id into v_id;
 return v_id;
end;
$function$;

create or replace function public.marsool_admin_activate_commission_policy(p_policy_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_policy public.marsool_commission_policies%rowtype;
begin
 if (select auth.uid()) is null or not private.is_platform_admin() then
  raise exception 'Platform administrator permission required' using errcode='42501';
 end if;
 if p_policy_id is null then raise exception 'Commission policy id is required'; end if;
 perform pg_advisory_xact_lock(hashtextextended('marsool:commission-policy',0));
 select * into v_policy from public.marsool_commission_policies where id=p_policy_id for update;
 if not found then raise exception 'Commission policy not found'; end if;
 update public.marsool_commission_policies set is_active=false where is_active;
 update public.marsool_commission_policies set is_active=true where id=p_policy_id;
 return jsonb_build_object('policy_id',p_policy_id,'policy_version',v_policy.policy_version,
  'commission_rate_percent',v_policy.commission_rate_percent,'active',true);
end;
$function$;

create or replace function public.marsool_admin_get_commission_policies()
returns table(policy_id uuid,policy_name text,policy_version integer,
 commission_rate_percent numeric,currency_code text,is_active boolean,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $function$
begin
 if (select auth.uid()) is null or not private.is_platform_admin() then
  raise exception 'Platform administrator permission required' using errcode='42501';
 end if;
 return query select p.id,p.policy_name,p.policy_version,p.commission_rate_percent,
  p.currency_code,p.is_active,p.created_at
 from public.marsool_commission_policies p order by p.created_at desc,p.policy_version desc;
end;
$function$;

create or replace function private.snapshot_marsool_commission_on_quote()
returns trigger language plpgsql set search_path=''
as $function$
declare v_policy public.marsool_commission_policies%rowtype;
begin
 select * into v_policy from public.marsool_commission_policies
 where is_active for share;
 if not found then
  raise exception 'An active administration-approved Marsool commission policy is required before quoting';
 end if;
 new.commission_policy_id:=v_policy.id;
 new.commission_rate_percent:=v_policy.commission_rate_percent;
 new.commission_amount:=round(new.quoted_fare*v_policy.commission_rate_percent/100,2);
 new.courier_net_amount:=new.quoted_fare-new.commission_amount;
 if new.commission_amount<0 or new.courier_net_amount<0 then
  raise exception 'Commission snapshot is outside the valid fare range';
 end if;
 return new;
end;
$function$;
revoke all on function private.snapshot_marsool_commission_on_quote() from public,anon,authenticated;
create trigger marsool_quote_event_commission_snapshot
before insert on public.marsool_delivery_quote_events
for each row execute function private.snapshot_marsool_commission_on_quote();

create or replace function private.copy_marsool_quote_commission_to_request()
returns trigger language plpgsql set search_path=''
as $function$
begin
 update public.marsool_delivery_requests
 set commission_policy_id=new.commission_policy_id,
  commission_rate_percent=new.commission_rate_percent,
  commission_amount=new.commission_amount,
  courier_net_amount=new.courier_net_amount
 where id=new.request_id;
 return new;
end;
$function$;
revoke all on function private.copy_marsool_quote_commission_to_request() from public,anon,authenticated;
create trigger marsool_quote_event_commission_request_snapshot
after insert on public.marsool_delivery_quote_events
for each row execute function private.copy_marsool_quote_commission_to_request();

revoke all on function public.marsool_admin_create_commission_policy(text,integer,numeric) from public,anon;
revoke all on function public.marsool_admin_activate_commission_policy(uuid) from public,anon;
revoke all on function public.marsool_admin_get_commission_policies() from public,anon;
grant execute on function public.marsool_admin_create_commission_policy(text,integer,numeric) to authenticated;
grant execute on function public.marsool_admin_activate_commission_policy(uuid) to authenticated;
grant execute on function public.marsool_admin_get_commission_policies() to authenticated;

comment on table public.marsool_commission_policies is
 'Versioned owner-managed Marsool commission rates. No rate is assumed; quote creation requires one active policy.';
comment on function public.marsool_admin_activate_commission_policy(uuid) is
 'Activates exactly one commission policy version. Existing quote snapshots remain unchanged.';

create or replace function private.guard_marsool_dispatch_requires_commission_snapshot()
returns trigger language plpgsql set search_path=''
as $function$
begin
 if new.request_status in ('open','offered','accepted','picked_up','in_transit','delivered')
   and (
    new.quoted_fare is null
    or new.commission_policy_id is null
    or new.commission_rate_percent is null
    or new.commission_amount is null
    or new.courier_net_amount is null
    or new.commission_amount<0
    or new.courier_net_amount<0
    or round(new.commission_amount+new.courier_net_amount,2)<>round(new.quoted_fare,2)
   ) then
  raise exception 'Marsool request cannot dispatch without a complete immutable commission snapshot';
 end if;
 return new;
end;
$function$;
revoke all on function private.guard_marsool_dispatch_requires_commission_snapshot() from public,anon,authenticated;
create trigger marsool_dispatch_requires_commission_snapshot
before update of request_status on public.marsool_delivery_requests
for each row execute function private.guard_marsool_dispatch_requires_commission_snapshot();
