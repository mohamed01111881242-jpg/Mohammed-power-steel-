-- Maaref Ambassadors: referral attribution, group links and auditable rewards.
-- This migration is intentionally prepared for review; it is NOT applied to production.

create table if not exists public.maaref_ambassadors (
  user_id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null,
  status text not null default 'active' check (status in ('active','paused','suspended')),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.maaref_ambassador_groups (
  id uuid primary key default gen_random_uuid(),
  ambassador_user_id uuid not null references public.maaref_ambassadors(user_id) on delete cascade,
  name text not null check (length(btrim(name)) between 2 and 120),
  platform text not null check (platform in ('facebook_group','facebook_page','instagram','whatsapp','other')),
  group_url text not null check (group_url ~* '^https?://'),
  referral_code text not null unique default encode(gen_random_bytes(7),'hex'),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists maaref_ambassador_groups_owner_idx on public.maaref_ambassador_groups(ambassador_user_id,created_at desc);

create table if not exists public.maaref_referral_clicks (
  id uuid primary key default gen_random_uuid(),
  token uuid not null unique,
  group_id uuid not null references public.maaref_ambassador_groups(id) on delete restrict,
  ambassador_user_id uuid not null references public.maaref_ambassadors(user_id) on delete restrict,
  visitor_key uuid not null,
  used_by_user_id uuid unique references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '30 days')
);
create index if not exists maaref_referral_clicks_group_seen_idx on public.maaref_referral_clicks(group_id,last_seen_at desc);
create index if not exists maaref_referral_clicks_group_visitor_idx on public.maaref_referral_clicks(group_id,visitor_key);

create table if not exists public.maaref_referrals (
  id uuid primary key default gen_random_uuid(),
  referred_user_id uuid not null unique references auth.users(id) on delete cascade,
  ambassador_user_id uuid not null references public.maaref_ambassadors(user_id) on delete restrict,
  group_id uuid not null references public.maaref_ambassador_groups(id) on delete restrict,
  referral_kind text not null check (referral_kind in ('customer','provider')),
  created_at timestamptz not null default now()
);
create index if not exists maaref_referrals_ambassador_idx on public.maaref_referrals(ambassador_user_id,created_at desc);
create index if not exists maaref_referrals_group_idx on public.maaref_referrals(group_id,created_at desc);

create table if not exists public.maaref_ambassador_commissions (
  id uuid primary key default gen_random_uuid(),
  ambassador_user_id uuid not null references public.maaref_ambassadors(user_id) on delete restrict,
  group_id uuid references public.maaref_ambassador_groups(id) on delete restrict,
  referred_user_id uuid not null references auth.users(id) on delete restrict,
  service_request_id uuid references public.service_requests(id) on delete restrict,
  commission_type text not null check (commission_type in ('customer_signup','customer_order','provider_order')),
  base_amount numeric(14,2) not null default 0 check (base_amount >= 0),
  rate numeric(8,6) not null default 0 check (rate >= 0),
  amount_egp numeric(14,2) not null check (amount_egp >= 0),
  status text not null default 'pending' check (status in ('pending','approved','paid','rejected')),
  reviewed_by uuid references auth.users(id) on delete set null,
  reviewed_at timestamptz,
  paid_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists maaref_commission_signup_once
  on public.maaref_ambassador_commissions(referred_user_id,commission_type)
  where commission_type='customer_signup';
create unique index if not exists maaref_commission_order_once
  on public.maaref_ambassador_commissions(service_request_id,ambassador_user_id,commission_type)
  where service_request_id is not null;
create index if not exists maaref_commissions_owner_status_idx
  on public.maaref_ambassador_commissions(ambassador_user_id,status,created_at desc);

alter table public.maaref_ambassadors enable row level security;
alter table public.maaref_ambassador_groups enable row level security;
alter table public.maaref_referral_clicks enable row level security;
alter table public.maaref_referrals enable row level security;
alter table public.maaref_ambassador_commissions enable row level security;

drop policy if exists maaref_ambassadors_read_self_or_admin on public.maaref_ambassadors;
create policy maaref_ambassadors_read_self_or_admin on public.maaref_ambassadors
for select to authenticated using (user_id=(select auth.uid()) or private.is_platform_admin());

drop policy if exists maaref_ambassador_groups_read_owner_or_admin on public.maaref_ambassador_groups;
create policy maaref_ambassador_groups_read_owner_or_admin on public.maaref_ambassador_groups
for select to authenticated using (ambassador_user_id=(select auth.uid()) or private.is_platform_admin());
drop policy if exists maaref_ambassador_groups_insert_owner on public.maaref_ambassador_groups;
create policy maaref_ambassador_groups_insert_owner on public.maaref_ambassador_groups
for insert to authenticated with check (
  ambassador_user_id=(select auth.uid())
  and exists(select 1 from public.maaref_ambassadors a where a.user_id=(select auth.uid()) and a.status='active')
);
drop policy if exists maaref_ambassador_groups_update_owner_or_admin on public.maaref_ambassador_groups;
create policy maaref_ambassador_groups_update_owner_or_admin on public.maaref_ambassador_groups
for update to authenticated using (ambassador_user_id=(select auth.uid()) or private.is_platform_admin())
with check (ambassador_user_id=(select auth.uid()) or private.is_platform_admin());

drop policy if exists maaref_referrals_read_owner_or_admin on public.maaref_referrals;
create policy maaref_referrals_read_owner_or_admin on public.maaref_referrals
for select to authenticated using (ambassador_user_id=(select auth.uid()) or private.is_platform_admin());

drop policy if exists maaref_commissions_read_owner_or_admin on public.maaref_ambassador_commissions;
create policy maaref_commissions_read_owner_or_admin on public.maaref_ambassador_commissions
for select to authenticated using (ambassador_user_id=(select auth.uid()) or private.is_platform_admin());

revoke all on public.maaref_referral_clicks from anon, authenticated;
revoke insert,update,delete on public.maaref_ambassadors from anon, authenticated;
revoke insert,update,delete on public.maaref_referrals from anon, authenticated;
revoke insert,update,delete on public.maaref_ambassador_commissions from anon, authenticated;
grant select on public.maaref_ambassadors,public.maaref_ambassador_groups,public.maaref_referrals,public.maaref_ambassador_commissions to authenticated;
grant insert,update on public.maaref_ambassador_groups to authenticated;

create or replace function public.maaref_attach_referral_from_auth()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare
  v_token uuid;
  v_kind text;
  v_click public.maaref_referral_clicks%rowtype;
begin
  begin
    v_token := nullif(new.raw_user_meta_data->>'maaref_referral_token','')::uuid;
  exception when others then
    return new;
  end;
  v_kind := coalesce(new.raw_user_meta_data->>'maaref_signup_type','');
  if v_token is null or v_kind not in ('customer','provider') then return new; end if;

  -- A previously issued token must stop working if its group or ambassador is disabled.
  select c.* into v_click
  from public.maaref_referral_clicks c
  join public.maaref_ambassador_groups g on g.id=c.group_id and g.is_active=true
  join public.maaref_ambassadors a on a.user_id=c.ambassador_user_id and a.status='active'
  where c.token=v_token and c.used_by_user_id is null and c.expires_at>now()
  for update of c;
  if not found or v_click.ambassador_user_id=new.id then return new; end if;

  insert into public.maaref_referrals(referred_user_id,ambassador_user_id,group_id,referral_kind)
  values(new.id,v_click.ambassador_user_id,v_click.group_id,v_kind)
  on conflict(referred_user_id) do nothing;

  update public.maaref_referral_clicks set used_by_user_id=new.id
  where id=v_click.id and used_by_user_id is null;
  return new;
end;
$function$;
revoke all on function public.maaref_attach_referral_from_auth() from public,anon,authenticated;
drop trigger if exists maaref_attach_referral_after_auth_insert on auth.users;
create trigger maaref_attach_referral_after_auth_insert
after insert on auth.users for each row execute function public.maaref_attach_referral_from_auth();

create or replace function public.maaref_award_customer_signup()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare v_ref public.maaref_referrals%rowtype;
begin
  if new.email_confirmed_at is null then return new; end if;
  if tg_op='UPDATE' and old.email_confirmed_at is not null then return new; end if;
  select * into v_ref from public.maaref_referrals r
    where r.referred_user_id=new.id and r.referral_kind='customer';
  if not found then return new; end if;
  insert into public.maaref_ambassador_commissions(
    ambassador_user_id,group_id,referred_user_id,commission_type,base_amount,rate,amount_egp,status
  ) values(v_ref.ambassador_user_id,v_ref.group_id,new.id,'customer_signup',0,0,5,'pending')
  on conflict do nothing;
  return new;
end;
$function$;
revoke all on function public.maaref_award_customer_signup() from public,anon,authenticated;
drop trigger if exists maaref_customer_signup_reward on auth.users;
create trigger maaref_customer_signup_reward
after insert or update of email_confirmed_at on auth.users
for each row execute function public.maaref_award_customer_signup();

create or replace function public.maaref_record_completed_order_commissions()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare
  v_price numeric(14,2);
  v_provider_owner uuid;
  v_customer_ref public.maaref_referrals%rowtype;
  v_provider_ref public.maaref_referrals%rowtype;
begin
  if new.status<>'completed' or old.status='completed' then return new; end if;

  select o.price,org.created_by into v_price,v_provider_owner
  from public.offers o
  join public.organizations org on org.id=o.provider_organization_id
  where o.request_id=new.id and o.status in ('accepted','approved')
  order by o.updated_at desc limit 1;
  if coalesce(v_price,0)<=0 then return new; end if;

  select * into v_customer_ref from public.maaref_referrals r
    where r.referred_user_id=new.created_by and r.referral_kind='customer';
  if found then
    insert into public.maaref_ambassador_commissions(
      ambassador_user_id,group_id,referred_user_id,service_request_id,commission_type,base_amount,rate,amount_egp,status
    ) values(v_customer_ref.ambassador_user_id,v_customer_ref.group_id,new.created_by,new.id,
      'customer_order',v_price,0.005,round(v_price*0.005,2),'pending')
    on conflict do nothing;
  end if;

  select * into v_provider_ref from public.maaref_referrals r
    where r.referred_user_id=v_provider_owner and r.referral_kind='provider';
  if found then
    insert into public.maaref_ambassador_commissions(
      ambassador_user_id,group_id,referred_user_id,service_request_id,commission_type,base_amount,rate,amount_egp,status
    ) values(v_provider_ref.ambassador_user_id,v_provider_ref.group_id,v_provider_owner,new.id,
      'provider_order',v_price,0.01,round(v_price*0.01,2),'pending')
    on conflict do nothing;
  end if;
  return new;
end;
$function$;
revoke all on function public.maaref_record_completed_order_commissions() from public,anon,authenticated;
drop trigger if exists maaref_completed_order_commissions on public.service_requests;
create trigger maaref_completed_order_commissions
after update of status on public.service_requests
for each row execute function public.maaref_record_completed_order_commissions();

create or replace function public.maaref_ambassador_dashboard()
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_user uuid := (select auth.uid()); v_result jsonb;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if not exists(select 1 from public.maaref_ambassadors a where a.user_id=v_user and a.status='active') then
    raise exception 'Active ambassador account required' using errcode='42501';
  end if;
  select jsonb_build_object(
    'ambassador',jsonb_build_object('user_id',a.user_id,'full_name',a.full_name,'status',a.status,'created_at',a.created_at),
    'totals',jsonb_build_object(
      'groups',(select count(*) from public.maaref_ambassador_groups g where g.ambassador_user_id=v_user and g.is_active),
      'visitors',(select count(distinct c.visitor_key) from public.maaref_referral_clicks c where c.ambassador_user_id=v_user),
      'signups',(select count(*) from public.maaref_referrals r where r.ambassador_user_id=v_user),
      'customer_signups',(select count(*) from public.maaref_referrals r where r.ambassador_user_id=v_user and r.referral_kind='customer'),
      'provider_signups',(select count(*) from public.maaref_referrals r where r.ambassador_user_id=v_user and r.referral_kind='provider'),
      'completed_orders',(select count(distinct c.service_request_id) from public.maaref_ambassador_commissions c where c.ambassador_user_id=v_user and c.service_request_id is not null),
      'pending',(select coalesce(sum(c.amount_egp),0) from public.maaref_ambassador_commissions c where c.ambassador_user_id=v_user and c.status='pending'),
      'approved',(select coalesce(sum(c.amount_egp),0) from public.maaref_ambassador_commissions c where c.ambassador_user_id=v_user and c.status='approved'),
      'paid',(select coalesce(sum(c.amount_egp),0) from public.maaref_ambassador_commissions c where c.ambassador_user_id=v_user and c.status='paid')
    ),
    'groups',coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',g.id,'name',g.name,'platform',g.platform,'group_url',g.group_url,
        'referral_code',g.referral_code,'is_active',g.is_active,'created_at',g.created_at,
        'visitors',(select count(distinct c.visitor_key) from public.maaref_referral_clicks c where c.group_id=g.id),
        'signups',(select count(*) from public.maaref_referrals r where r.group_id=g.id),
        'orders',(select count(distinct c.service_request_id) from public.maaref_ambassador_commissions c where c.group_id=g.id and c.service_request_id is not null),
        'earned',(select coalesce(sum(c.amount_egp),0) from public.maaref_ambassador_commissions c where c.group_id=g.id and c.status in ('pending','approved','paid'))
      ) order by g.created_at desc) from public.maaref_ambassador_groups g where g.ambassador_user_id=v_user
    ),'[]'::jsonb)
  ) into v_result from public.maaref_ambassadors a where a.user_id=v_user;
  return v_result;
end;
$function$;
revoke all on function public.maaref_ambassador_dashboard() from public,anon;
grant execute on function public.maaref_ambassador_dashboard() to authenticated;

create or replace function public.maaref_admin_list_ambassadors()
returns table(user_id uuid,email text,full_name text,status text,created_at timestamptz,groups_count bigint,visitors bigint,signups bigint,pending_egp numeric,approved_egp numeric,paid_egp numeric)
language plpgsql stable security definer set search_path=''
as $function$
begin
  if (select auth.uid()) is null or not private.is_platform_admin() then raise exception 'Platform owner access required' using errcode='42501'; end if;
  return query
  select a.user_id,u.email::text,a.full_name,a.status,a.created_at,
    (select count(*) from public.maaref_ambassador_groups g where g.ambassador_user_id=a.user_id),
    (select count(distinct c.visitor_key) from public.maaref_referral_clicks c where c.ambassador_user_id=a.user_id),
    (select count(*) from public.maaref_referrals r where r.ambassador_user_id=a.user_id),
    (select coalesce(sum(c.amount_egp),0) from public.maaref_ambassador_commissions c where c.ambassador_user_id=a.user_id and c.status='pending'),
    (select coalesce(sum(c.amount_egp),0) from public.maaref_ambassador_commissions c where c.ambassador_user_id=a.user_id and c.status='approved'),
    (select coalesce(sum(c.amount_egp),0) from public.maaref_ambassador_commissions c where c.ambassador_user_id=a.user_id and c.status='paid')
  from public.maaref_ambassadors a join auth.users u on u.id=a.user_id order by a.created_at desc;
end;
$function$;
revoke all on function public.maaref_admin_list_ambassadors() from public,anon;
grant execute on function public.maaref_admin_list_ambassadors() to authenticated;

create or replace function public.maaref_admin_set_ambassador_status(p_user_id uuid,p_status text)
returns void language plpgsql security definer set search_path=''
as $function$
begin
  if (select auth.uid()) is null or not private.is_platform_admin() then
    raise exception 'Platform owner access required' using errcode='42501';
  end if;
  if p_status not in ('active','paused','suspended') then raise exception 'Unsupported ambassador status'; end if;
  update public.maaref_ambassadors set status=p_status,updated_at=now() where user_id=p_user_id;
  if not found then raise exception 'Ambassador account not found'; end if;
end;
$function$;
revoke all on function public.maaref_admin_set_ambassador_status(uuid,text) from public,anon;
grant execute on function public.maaref_admin_set_ambassador_status(uuid,text) to authenticated;


create or replace function public.maaref_admin_list_commissions(p_status text default 'pending')
returns table(id uuid,ambassador_user_id uuid,ambassador_name text,group_name text,commission_type text,base_amount numeric,rate numeric,amount_egp numeric,status text,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $function$
begin
  if (select auth.uid()) is null or not private.is_platform_admin() then raise exception 'Platform owner access required' using errcode='42501'; end if;
  return query
  select c.id,c.ambassador_user_id,a.full_name,g.name,c.commission_type,c.base_amount,c.rate,c.amount_egp,c.status,c.created_at
  from public.maaref_ambassador_commissions c
  join public.maaref_ambassadors a on a.user_id=c.ambassador_user_id
  left join public.maaref_ambassador_groups g on g.id=c.group_id
  where p_status is null or c.status=p_status
  order by c.created_at desc limit 500;
end;
$function$;
revoke all on function public.maaref_admin_list_commissions(text) from public,anon;
grant execute on function public.maaref_admin_list_commissions(text) to authenticated;

create or replace function public.maaref_admin_review_commission(p_commission_id uuid,p_decision text)
returns void language plpgsql security definer set search_path=''
as $function$
declare v_status text;
begin
  if (select auth.uid()) is null or not private.is_platform_admin() then raise exception 'Platform owner access required' using errcode='42501'; end if;
  if p_decision not in ('approved','rejected','paid') then raise exception 'Unsupported commission decision'; end if;
  select status into v_status from public.maaref_ambassador_commissions where id=p_commission_id for update;
  if not found then raise exception 'Commission not found'; end if;
  if p_decision='approved' and v_status<>'pending' then raise exception 'Only pending commissions can be approved'; end if;
  if p_decision='rejected' and v_status<>'pending' then raise exception 'Only pending commissions can be rejected'; end if;
  if p_decision='paid' and v_status<>'approved' then raise exception 'Only approved commissions can be marked paid'; end if;
  update public.maaref_ambassador_commissions set status=p_decision,reviewed_by=auth.uid(),reviewed_at=now(),
    paid_at=case when p_decision='paid' then now() else paid_at end,updated_at=now()
  where id=p_commission_id;
end;
$function$;
revoke all on function public.maaref_admin_review_commission(uuid,text) from public,anon;
grant execute on function public.maaref_admin_review_commission(uuid,text) to authenticated;

comment on table public.maaref_ambassadors is 'Admin-created Maaref community ambassadors; no public self-registration.';
comment on table public.maaref_ambassador_groups is 'One stable referral code per ambassador-owned social group or page.';
comment on table public.maaref_referrals is 'Permanent first-touch referral attribution captured at account creation.';
comment on table public.maaref_ambassador_commissions is 'Auditable reward ledger: EGP 5 per confirmed customer signup, 0.5% per completed referred customer order, 1% per completed order of a referred provider.';
