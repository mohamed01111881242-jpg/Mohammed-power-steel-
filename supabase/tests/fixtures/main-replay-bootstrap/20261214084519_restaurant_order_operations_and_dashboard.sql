
create table if not exists public.restaurant_order_operations (
  request_id uuid primary key references public.service_requests(id) on delete cascade,
  restaurant_organization_id uuid not null references public.organizations(id) on delete cascade,
  status text not null default 'confirmed'
    check (status in ('confirmed','preparing','ready')),
  prep_minutes integer not null default 20
    check (prep_minutes between 5 and 240),
  kitchen_note text not null default '' check (char_length(kitchen_note) <= 1000),
  updated_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists restaurant_order_operations_org_status_idx
  on public.restaurant_order_operations(restaurant_organization_id,status,updated_at desc);

alter table public.restaurant_order_operations enable row level security;

drop policy if exists restaurant_order_operations_manager_read
  on public.restaurant_order_operations;
create policy restaurant_order_operations_manager_read
  on public.restaurant_order_operations
  for select to authenticated
  using (
    private.has_org_role(restaurant_organization_id,array['owner','admin','manager'])
    or private.is_platform_admin()
  );

grant select on public.restaurant_order_operations to authenticated;
revoke insert, update, delete on public.restaurant_order_operations from anon, authenticated;

create or replace function public.list_restaurant_orders(
  p_restaurant_organization_id uuid,
  p_limit integer default 80
)
returns table(
  request_id uuid,
  request_title text,
  request_details text,
  request_city text,
  request_created_at timestamptz,
  request_status text,
  order_status text,
  prep_minutes integer,
  kitchen_note text,
  food_total numeric,
  items jsonb
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if (select auth.uid()) is null
     or not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])
     or not exists(select 1 from public.organizations
       where id=p_restaurant_organization_id and account_type='restaurant') then
    raise exception 'Restaurant manager access required' using errcode='42501';
  end if;

  return query
  select r.id,r.title,r.details,r.city,r.created_at,r.status,
    coalesce(op.status,'confirmed'),
    coalesce(op.prep_minutes,20),
    coalesce(op.kitchen_note,''),
    coalesce(lines.total,0)::numeric,
    coalesce(lines.items,'[]'::jsonb)
  from public.service_requests r
  join public.offers accepted
    on accepted.request_id=r.id
   and accepted.provider_organization_id=p_restaurant_organization_id
   and accepted.status='accepted'
  left join public.restaurant_order_operations op
    on op.request_id=r.id and op.restaurant_organization_id=p_restaurant_organization_id
  left join lateral (
    select sum(i.line_total_egp)::numeric as total,
      jsonb_agg(jsonb_build_object(
        'name',i.item_name,'variant',i.variant_name,'quantity',i.quantity,
        'unit_price',i.unit_price_egp,'extras',i.extras_total_egp,
        'line_total',i.line_total_egp,'addons',i.addons
      ) order by i.created_at) as items
    from public.restaurant_order_items i
    where i.request_id=r.id and i.restaurant_organization_id=p_restaurant_organization_id
  ) lines on true
  where r.request_type='food_order'
    and r.targeted_provider_organization_id=p_restaurant_organization_id
  group by r.id,r.title,r.details,r.city,r.created_at,r.status,
    op.status,op.prep_minutes,op.kitchen_note,lines.total,lines.items
  order by r.created_at desc
  limit greatest(1,least(coalesce(p_limit,80),200));
end;
$function$;

revoke all on function public.list_restaurant_orders(uuid,integer) from public,anon;
grant execute on function public.list_restaurant_orders(uuid,integer) to authenticated;

create or replace function public.update_restaurant_order_stage(
  p_restaurant_organization_id uuid,
  p_request_id uuid,
  p_status text,
  p_prep_minutes integer default null,
  p_kitchen_note text default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_current text;
  v_next text := p_status;
begin
  if (select auth.uid()) is null
     or not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])
     or not exists(select 1 from public.organizations
       where id=p_restaurant_organization_id and account_type='restaurant') then
    raise exception 'Restaurant manager access required' using errcode='42501';
  end if;

  if v_next not in ('confirmed','preparing','ready') then
    raise exception 'Invalid restaurant order stage';
  end if;

  if not exists(
    select 1 from public.service_requests r
    join public.offers o on o.request_id=r.id
    where r.id=p_request_id
      and r.request_type='food_order'
      and r.targeted_provider_organization_id=p_restaurant_organization_id
      and o.provider_organization_id=p_restaurant_organization_id
      and o.status='accepted'
  ) then
    raise exception 'Accepted restaurant order not found' using errcode='42501';
  end if;

  insert into public.restaurant_order_operations(
    request_id,restaurant_organization_id,status,updated_by
  ) values(p_request_id,p_restaurant_organization_id,'confirmed',(select auth.uid()))
  on conflict(request_id) do nothing;

  select status into v_current
  from public.restaurant_order_operations
  where request_id=p_request_id
    and restaurant_organization_id=p_restaurant_organization_id
  for update;

  if v_current is null then
    raise exception 'Restaurant order operation not found';
  end if;

  if v_next<>v_current and not (
    (v_current='confirmed' and v_next='preparing')
    or (v_current='preparing' and v_next='ready')
  ) then
    raise exception 'Order stage can only move forward: confirmed, preparing, ready';
  end if;

  update public.restaurant_order_operations
  set status=v_next,
      prep_minutes=coalesce(p_prep_minutes,prep_minutes),
      kitchen_note=coalesce(left(p_kitchen_note,1000),kitchen_note),
      updated_by=(select auth.uid()),
      updated_at=now()
  where request_id=p_request_id
    and restaurant_organization_id=p_restaurant_organization_id;

  return v_next;
end;
$function$;

revoke all on function public.update_restaurant_order_stage(uuid,uuid,text,integer,text) from public,anon;
grant execute on function public.update_restaurant_order_stage(uuid,uuid,text,integer,text) to authenticated;
