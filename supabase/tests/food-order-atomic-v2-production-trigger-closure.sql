-- Disposable trigger-dependency closure for the production service_requests INSERT path.
-- Definitions below mirror the inspected live trigger bodies and only add the referenced fixture objects.
\set ON_ERROR_STOP on

alter table public.organizations
  add column if not exists city text,
  add column if not exists created_by uuid,
  add column if not exists specialties text[] not null default '{}',
  add column if not exists service_areas text[] not null default '{}';

create table public.subscription_plans(
 id uuid primary key default gen_random_uuid(),
 code text not null unique,
 name text not null,
 description text not null default '',
 price_egp numeric not null default 0,
 billing_period_days integer not null default 30,
 features jsonb not null default '{}',
 is_free boolean not null default true,
 is_active boolean not null default true,
 display_order integer not null default 0,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create table public.subscriptions(
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null unique references public.organizations(id),
 plan_id uuid not null references public.subscription_plans(id),
 status text not null,
 started_at timestamptz not null default now(),
 current_period_start timestamptz not null default now(),
 current_period_end timestamptz not null,
 grace_until timestamptz not null,
 trial_started_at timestamptz,
 trial_ends_at timestamptz,
 auto_renew boolean not null default false,
 auto_renew_consent_at timestamptz,
 canceled_at timestamptz,
 cancellation_reason text,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
insert into public.subscription_plans(code,name,features,is_free,is_active)
values('free','Free','{"monthly_requests":1000,"monthly_offers":1000,"team_members":10}'::jsonb,true,true);

create table public.service_request_timeline(
 id uuid primary key default gen_random_uuid(),
 request_id uuid not null references public.service_requests(id) on delete cascade,
 event_type text not null,
 old_status text,
 new_status text,
 actor_user_id uuid,
 event_details jsonb not null default '{}',
 created_at timestamptz not null default now()
);
create table public.maaref_notifications(
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null,
 event_key text not null,
 category text not null,
 title text not null,
 body text not null,
 target_path text not null,
 payload jsonb not null default '{}',
 read_at timestamptz,
 created_at timestamptz not null default now(),
 unique(user_id,event_key)
);
create table public.maaref_notification_jobs(
 id uuid primary key default gen_random_uuid(),
 notification_id uuid not null references public.maaref_notifications(id) on delete cascade,
 user_id uuid not null,
 channel text not null,
 status text not null default 'pending',
 attempts integer not null default 0,
 next_attempt_at timestamptz not null default now(),
 last_error text,
 sent_at timestamptz,
 created_at timestamptz not null default now(),
 unique(notification_id,channel)
);
create table public.restaurant_delivery_partners(
 id uuid primary key default gen_random_uuid(),
 restaurant_organization_id uuid not null,
 delivery_organization_id uuid not null,
 priority integer not null default 0,
 is_active boolean not null default true,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create table public.restaurant_external_delivery_dispatch(
 id uuid primary key default gen_random_uuid(),
 delivery_request_id uuid not null,
 restaurant_organization_id uuid not null,
 delivery_organization_id uuid not null,
 partner_priority integer not null,
 status text not null,
 offer_id uuid,
 responded_by uuid,
 responded_at timestamptz,
 response_notes text,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(delivery_request_id,delivery_organization_id)
);

create or replace function public.get_organization_subscription_access(p_organization_id uuid)
returns jsonb language plpgsql stable set search_path=''
as $function$
declare v_sub public.subscriptions%rowtype; v_plan public.subscription_plans%rowtype;
        v_access text; v_access_until timestamptz;
begin
 if (select auth.uid()) is null or not private.is_org_member(p_organization_id) then
  raise exception 'Not authorized to inspect this organization subscription';
 end if;
 select * into v_sub from public.subscriptions where organization_id=p_organization_id;
 if not found then
  select * into v_plan from public.subscription_plans where code='free' and is_active=true;
  return jsonb_build_object('status','free','plan_code',v_plan.code,'plan_name',v_plan.name,
    'features',v_plan.features,'access_until',null,'days_remaining',null);
 end if;
 select * into v_plan from public.subscription_plans where id=v_sub.plan_id;
 if v_sub.status='trialing' then
  if now()<=coalesce(v_sub.trial_ends_at,v_sub.current_period_end) then
   v_access:='trialing'; v_access_until:=coalesce(v_sub.trial_ends_at,v_sub.current_period_end);
  else v_access:='expired'; v_access_until:=coalesce(v_sub.trial_ends_at,v_sub.current_period_end); end if;
 elsif now()<=v_sub.current_period_end then
  v_access:=case when v_sub.status='canceled' then 'canceled' else 'active' end;
  v_access_until:=v_sub.current_period_end;
 elsif now()<=v_sub.grace_until then v_access:='grace'; v_access_until:=v_sub.grace_until;
 else v_access:='expired'; v_access_until:=v_sub.grace_until; end if;
 if v_access='expired' then
  select * into v_plan from public.subscription_plans where code='free' and is_active=true;
 end if;
 return jsonb_build_object('status',v_access,'record_status',v_sub.status,'plan_code',v_plan.code,
  'plan_name',v_plan.name,'features',v_plan.features,'period_end',v_sub.current_period_end,
  'trial_ends_at',v_sub.trial_ends_at,'grace_until',v_sub.grace_until,'access_until',v_access_until,
  'days_remaining',greatest(0,ceil(extract(epoch from(v_access_until-now()))/86400.0)));
end
$function$;

create or replace function private.queue_maaref_notification(
 p_user_id uuid,p_event_key text,p_category text,p_title text,p_body text,p_target_path text,p_payload jsonb default '{}'::jsonb
) returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_id uuid;
begin
 if p_user_id is null then return null; end if;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(p_user_id,p_event_key,p_category,p_title,p_body,p_target_path,coalesce(p_payload,'{}'::jsonb))
 on conflict(user_id,event_key) do nothing returning id into v_id;
 if v_id is not null then
  insert into public.maaref_notification_jobs(notification_id,user_id,channel)
  values(v_id,p_user_id,'push'),(v_id,p_user_id,'whatsapp')
  on conflict(notification_id,channel) do nothing;
 end if;
 return v_id;
end
$function$;

create or replace function private.enforce_subscription_limits()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare v_org_id uuid; v_metric text; v_limit integer; v_used integer; v_access jsonb; v_features jsonb;
begin
 if (select auth.uid()) is null then return new; end if;
 if tg_table_name='service_requests' then
  v_org_id:=new.organization_id; v_metric:='monthly_requests';
 elsif tg_table_name='offers' then
  if exists(select 1 from public.service_requests r where r.id=new.request_id and r.title like 'طلب توصيل خارجي:%') then return new; end if;
  v_org_id:=new.provider_organization_id; v_metric:='monthly_offers';
 elsif tg_table_name='memberships' then
  v_org_id:=new.organization_id; v_metric:='team_members';
  if new.user_id=(select auth.uid()) and new.member_role='owner'
   and not exists(select 1 from public.memberships m where m.organization_id=v_org_id)
   and exists(select 1 from public.organizations o where o.id=v_org_id and o.created_by=(select auth.uid())) then return new; end if;
 else raise exception 'Unsupported quota table'; end if;
 perform pg_advisory_xact_lock(hashtextextended(v_org_id::text,0));
 v_access:=public.get_organization_subscription_access(v_org_id);
 v_features:=coalesce(v_access->'features','{}'::jsonb);
 v_limit:=coalesce(nullif(v_features->>v_metric,'')::integer,2147483647);
 if tg_table_name='service_requests' then
  select count(*)::integer into v_used from public.service_requests r where r.organization_id=v_org_id and r.created_at>=date_trunc('month',now());
 elsif tg_table_name='offers' then
  select count(*)::integer into v_used from public.offers o where o.provider_organization_id=v_org_id and o.created_at>=date_trunc('month',now());
 else
  select count(*)::integer into v_used from public.memberships m where m.organization_id=v_org_id;
 end if;
 if v_used>=v_limit then raise exception using errcode='P0001',message='Monthly subscription request limit reached'; end if;
 return new;
end
$function$;

create or replace function private.notify_maaref_matching_providers()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare v_user_id uuid;
begin
 if new.is_public is not true or new.status<>'open' then return new; end if;
 for v_user_id in
  select distinct m.user_id from public.organizations o join public.memberships m on m.organization_id=o.id
  where o.id<>new.organization_id
   and (new.targeted_provider_organization_id is null or o.id<>new.targeted_provider_organization_id)
   and m.user_id<>new.created_by
   and ((o.account_type='restaurant' and new.request_type='food_order')
    or (o.account_type='delivery_company' and new.request_type='delivery')
    or (o.account_type not in('restaurant','delivery_company') and new.request_type not in('food_order','delivery')))
   and ((nullif(trim(coalesce(new.city,'')),'') is not null and nullif(trim(coalesce(o.city,'')),'') is not null
      and lower(trim(new.city))=lower(trim(o.city)))
    or (nullif(trim(coalesce(new.city,'')),'') is not null and exists(
      select 1 from unnest(coalesce(o.service_areas,'{}'::text[])) a where length(trim(a))>=2
       and (lower(trim(new.city))=lower(trim(a)) or lower(new.city) like '%'||lower(trim(a))||'%'
        or lower(trim(a)) like '%'||lower(trim(new.city))||'%')))
    or exists(select 1 from unnest(coalesce(o.specialties,'{}'::text[])) s
      where length(trim(s))>=2 and (new.details ilike '%'||trim(s)||'%' or new.title ilike '%'||trim(s)||'%')))
 loop
  perform private.queue_maaref_notification(v_user_id,'request:'||new.id::text,
   case when new.request_type='delivery' then 'delivery' else 'new_request' end,
   case when new.request_type='delivery' then 'طلب توصيل جديد مناسب لك' else 'طلب جديد مناسب لنشاطك' end,
   left(new.title||case when new.city is not null then ' · '||new.city else '' end,220),
   'provider.html#requests',jsonb_build_object('request_id',new.id,'request_type',new.request_type,'city',new.city));
 end loop;
 return new;
end
$function$;

create or replace function private.notify_maaref_targeted_restaurant_food_order()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare v_user_id uuid;
begin
 if new.request_type<>'food_order' or new.targeted_provider_organization_id is null then return new; end if;
 for v_user_id in select distinct m.user_id from public.memberships m
  where m.organization_id=new.targeted_provider_organization_id and m.user_id is not null
 loop
  perform private.queue_maaref_notification(v_user_id,'restaurant-food-order:'||new.id::text,'delivery',
   'طلب طعام جديد وصل للمطعم',
   left(coalesce(new.title,'طلب طعام جديد')||case when nullif(trim(coalesce(new.city,'')),'') is not null then ' · '||trim(new.city) else '' end,220),
   'provider.html#requests',jsonb_build_object('request_id',new.id,'request_type',new.request_type,
   'restaurant_organization_id',new.targeted_provider_organization_id));
 end loop;
 return new;
end
$function$;

create or replace function public.capture_service_request_timeline()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid;
begin
 v_actor:=auth.uid();
 if tg_op='INSERT' then
  insert into public.service_request_timeline(request_id,event_type,new_status,actor_user_id,event_details,created_at)
  values(new.id,'request_created',new.status,coalesce(v_actor,new.created_by),
   jsonb_build_object('request_type',new.request_type,'title',new.title,'city',new.city),coalesce(new.created_at,now()));
  return new;
 end if;
 if new.status is distinct from old.status then
  insert into public.service_request_timeline(request_id,event_type,old_status,new_status,actor_user_id,event_details)
  values(new.id,'status_changed',old.status,new.status,v_actor,
   jsonb_build_object('request_type',new.request_type,'title',new.title));
 end if;
 return new;
end
$function$;

create or replace function private.create_delivery_request_for_food_order()
returns trigger language plpgsql security definer set search_path=''
as $function$
begin return new; end
$function$;

create or replace function public.enqueue_restaurant_external_delivery_partners()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare v_restaurant uuid;
begin
 if new.request_type<>'delivery' then return new; end if;
 v_restaurant:=new.organization_id;
 if not exists(select 1 from public.organizations o where o.id=v_restaurant and o.account_type='restaurant') then
  if new.parent_request_id is not null then
   select p.targeted_provider_organization_id into v_restaurant from public.service_requests p
   where p.id=new.parent_request_id and p.request_type='food_order';
  end if;
 end if;
 if v_restaurant is null or not exists(select 1 from public.organizations o where o.id=v_restaurant and o.account_type='restaurant') then return new; end if;
 insert into public.restaurant_external_delivery_dispatch(
  delivery_request_id,restaurant_organization_id,delivery_organization_id,partner_priority,status)
 select new.id,v_restaurant,p.delivery_organization_id,p.priority,'pending'
 from public.restaurant_delivery_partners p join public.organizations d on d.id=p.delivery_organization_id
 where p.restaurant_organization_id=v_restaurant and p.is_active=true
  and d.account_type='delivery_company' and d.is_listed=true
 on conflict(delivery_request_id,delivery_organization_id) do update
  set partner_priority=excluded.partner_priority,updated_at=now()
  where public.restaurant_external_delivery_dispatch.status='pending';
 return new;
end
$function$;

-- Match the production AFTER/BEFORE INSERT trigger set that runs for a food_order.
create trigger enforce_request_plan_limit before insert on public.service_requests
for each row execute function private.enforce_subscription_limits();
create trigger create_delivery_request_after_food_order after insert on public.service_requests
for each row execute function private.create_delivery_request_for_food_order();
create trigger enqueue_restaurant_external_delivery_partners after insert on public.service_requests
for each row execute function public.enqueue_restaurant_external_delivery_partners();
create trigger maaref_notify_matching_providers_after_insert after insert on public.service_requests
for each row execute function private.notify_maaref_matching_providers();
create trigger maaref_notify_targeted_restaurant_food_order after insert on public.service_requests
for each row execute function private.notify_maaref_targeted_restaurant_food_order();
create trigger service_request_timeline_capture after insert on public.service_requests
for each row execute function public.capture_service_request_timeline();

-- A restaurant member is needed to exercise both production notification triggers.
update public.organizations set created_by='90000000-0000-4000-8000-000000000001'
where id='10000000-0000-4000-8000-000000000001';
update public.organizations set city='Cairo',created_by='80000000-0000-4000-8000-000000000001'
where id='20000000-0000-4000-8000-000000000001';
insert into public.memberships(organization_id,user_id,member_role)
values('20000000-0000-4000-8000-000000000001','80000000-0000-4000-8000-000000000001','owner');

-- Keep one other matching restaurant in Cairo to prove generic matching still works.
update public.organizations set city='Cairo',created_by='80000000-0000-4000-8000-000000000002'
where id='20000000-0000-4000-8000-000000000007';
insert into public.memberships(organization_id,user_id,member_role)
values('20000000-0000-4000-8000-000000000007','90000000-0000-4000-8000-000000000015','owner');

-- The regression script runs as the authenticated API role, not as postgres.
grant select,update on all tables in schema public to authenticated;
-- The broad disposable fixture grant above must not expose the private handoff table.
-- Live production intentionally has no direct authenticated or anonymous table grants here.
revoke all on public.delivery_handoff_details from anon,authenticated;
