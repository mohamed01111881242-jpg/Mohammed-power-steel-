
create table if not exists public.provider_reward_points_config (
  id boolean primary key default true check (id = true),
  points_per_completed_work integer not null default 10 check (points_per_completed_work between 0 and 10000),
  updated_at timestamptz not null default now(),
  updated_by uuid
);

insert into public.provider_reward_points_config (id, points_per_completed_work)
values (true, 10)
on conflict (id) do nothing;

create table if not exists public.provider_reward_points_ledger (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  points integer not null check (points <> 0),
  entry_type text not null check (entry_type in ('completed_work','redemption','admin_adjustment','reversal')),
  source_offer_id uuid references public.offers(id) on delete set null,
  description text not null,
  created_at timestamptz not null default now(),
  created_by uuid
);

create unique index if not exists provider_reward_points_one_award_per_offer
  on public.provider_reward_points_ledger(source_offer_id)
  where source_offer_id is not null and entry_type = 'completed_work';

create index if not exists provider_reward_points_org_created
  on public.provider_reward_points_ledger(organization_id, created_at desc);

alter table public.provider_reward_points_config enable row level security;
alter table public.provider_reward_points_ledger enable row level security;
revoke all on public.provider_reward_points_config from anon, authenticated;
revoke all on public.provider_reward_points_ledger from anon, authenticated;

create or replace function private.award_provider_points_on_completed_request()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_points integer;
  v_offer record;
begin
  if new.status = 'completed' and old.status is distinct from 'completed' then
    select c.points_per_completed_work
      into v_points
    from public.provider_reward_points_config c
    where c.id = true;

    v_points := coalesce(v_points, 0);

    if v_points > 0 then
      for v_offer in
        select o.id, o.provider_organization_id
        from public.offers o
        where o.request_id = new.id
          and o.status in ('accepted','approved')
      loop
        insert into public.provider_reward_points_ledger
          (organization_id, points, entry_type, source_offer_id, description, created_by)
        values
          (v_offer.provider_organization_id, v_points, 'completed_work',
           v_offer.id, 'نقاط معارف مقابل إتمام طلب خدمة', new.created_by)
        on conflict (source_offer_id)
          where source_offer_id is not null and entry_type = 'completed_work'
        do nothing;
      end loop;
    end if;
  end if;
  return new;
end;
$function$;

drop trigger if exists provider_points_on_request_completed on public.service_requests;
create trigger provider_points_on_request_completed
after update of status on public.service_requests
for each row
when (new.status = 'completed' and old.status is distinct from 'completed')
execute function private.award_provider_points_on_completed_request();

create or replace function public.get_provider_reward_wallet(p_organization_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_user uuid := (select auth.uid());
  v_result jsonb;
  v_rate integer;
begin
  if v_user is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if not private.is_org_member(p_organization_id) then
    raise exception 'Organization membership required' using errcode = '42501';
  end if;

  select coalesce(c.points_per_completed_work, 0)
    into v_rate
  from public.provider_reward_points_config c
  where c.id = true;

  select jsonb_build_object(
    'organization_id', p_organization_id,
    'balance_points', coalesce(sum(l.points), 0),
    'earned_points', coalesce(sum(case when l.points > 0 then l.points else 0 end), 0),
    'spent_points', coalesce(sum(case when l.points < 0 then -l.points else 0 end), 0),
    'points_per_completed_work', coalesce(v_rate, 0),
    'recent_entries', coalesce((
      select jsonb_agg(jsonb_build_object(
        'points', x.points,
        'entry_type', x.entry_type,
        'description', x.description,
        'created_at', x.created_at
      ) order by x.created_at desc)
      from (
        select points, entry_type, description, created_at
        from public.provider_reward_points_ledger
        where organization_id = p_organization_id
        order by created_at desc
        limit 10
      ) x
    ), '[]'::jsonb)
  )
  into v_result
  from public.provider_reward_points_ledger l
  where l.organization_id = p_organization_id;

  return coalesce(v_result, jsonb_build_object(
    'organization_id', p_organization_id,
    'balance_points', 0,
    'earned_points', 0,
    'spent_points', 0,
    'points_per_completed_work', coalesce(v_rate, 0),
    'recent_entries', '[]'::jsonb
  ));
end;
$function$;

create or replace function public.admin_update_provider_reward_points_config(p_points_per_completed_work integer)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not private.is_platform_admin() then
    raise exception 'Platform administrator access required' using errcode = '42501';
  end if;
  if p_points_per_completed_work is null or p_points_per_completed_work < 0 or p_points_per_completed_work > 10000 then
    raise exception 'Points must be between 0 and 10000' using errcode = '22023';
  end if;
  insert into public.provider_reward_points_config(id, points_per_completed_work, updated_at, updated_by)
  values (true, p_points_per_completed_work, now(), auth.uid())
  on conflict (id) do update
    set points_per_completed_work = excluded.points_per_completed_work,
        updated_at = now(),
        updated_by = auth.uid();
  return true;
end;
$function$;

revoke all on function public.get_provider_reward_wallet(uuid) from public, anon;
grant execute on function public.get_provider_reward_wallet(uuid) to authenticated;
revoke all on function public.admin_update_provider_reward_points_config(integer) from public, anon;
grant execute on function public.admin_update_provider_reward_points_config(integer) to authenticated;
