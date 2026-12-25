
create table if not exists public.maaref_notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  event_key text not null,
  category text not null check (category in ('new_request','new_offer','offer_status','system','message','delivery')),
  title text not null,
  body text not null default '',
  target_path text not null default 'customer.html',
  payload jsonb not null default '{}'::jsonb,
  read_at timestamptz,
  created_at timestamptz not null default now(),
  unique (user_id,event_key)
);
create index if not exists maaref_notifications_user_created_idx
  on public.maaref_notifications(user_id,created_at desc);
create index if not exists maaref_notifications_unread_idx
  on public.maaref_notifications(user_id,created_at desc) where read_at is null;

create table if not exists public.maaref_notification_preferences (
  user_id uuid primary key references auth.users(id) on delete cascade,
  in_app_enabled boolean not null default true,
  push_enabled boolean not null default true,
  whatsapp_enabled boolean not null default false,
  whatsapp_phone text,
  whatsapp_consent_at timestamptz,
  updated_at timestamptz not null default now(),
  constraint maaref_whatsapp_consent_guard check (
    whatsapp_enabled = false or
    (whatsapp_phone is not null and length(regexp_replace(whatsapp_phone,'[^0-9]','','g')) between 10 and 15
      and whatsapp_consent_at is not null)
  )
);

create table if not exists public.maaref_push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  endpoint text not null,
  p256dh text not null,
  auth_secret text not null,
  user_agent text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(user_id,endpoint)
);
create index if not exists maaref_push_subscriptions_user_idx
  on public.maaref_push_subscriptions(user_id);

create table if not exists public.maaref_notification_jobs (
  id uuid primary key default gen_random_uuid(),
  notification_id uuid not null references public.maaref_notifications(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  channel text not null check (channel in ('push','whatsapp')),
  status text not null default 'pending' check (status in ('pending','processing','sent','skipped','failed')),
  attempts integer not null default 0,
  next_attempt_at timestamptz not null default now(),
  last_error text,
  sent_at timestamptz,
  created_at timestamptz not null default now(),
  unique(notification_id,channel)
);
create index if not exists maaref_notification_jobs_pending_idx
  on public.maaref_notification_jobs(status,next_attempt_at) where status in ('pending','failed');

alter table public.maaref_notifications enable row level security;
alter table public.maaref_notification_preferences enable row level security;
alter table public.maaref_push_subscriptions enable row level security;
alter table public.maaref_notification_jobs enable row level security;

revoke all on public.maaref_notifications from anon, public;
revoke all on public.maaref_notification_preferences from anon, public;
revoke all on public.maaref_push_subscriptions from anon, public;
revoke all on public.maaref_notification_jobs from anon, authenticated, public;

grant select on public.maaref_notifications to authenticated;
grant select,insert,update on public.maaref_notification_preferences to authenticated;
grant select,insert,update,delete on public.maaref_push_subscriptions to authenticated;

drop policy if exists maaref_notifications_select_own on public.maaref_notifications;
create policy maaref_notifications_select_own on public.maaref_notifications
for select to authenticated using ((select auth.uid()) = user_id);

drop policy if exists maaref_preferences_select_own on public.maaref_notification_preferences;
create policy maaref_preferences_select_own on public.maaref_notification_preferences
for select to authenticated using ((select auth.uid()) = user_id);
drop policy if exists maaref_preferences_insert_own on public.maaref_notification_preferences;
create policy maaref_preferences_insert_own on public.maaref_notification_preferences
for insert to authenticated with check ((select auth.uid()) = user_id);
drop policy if exists maaref_preferences_update_own on public.maaref_notification_preferences;
create policy maaref_preferences_update_own on public.maaref_notification_preferences
for update to authenticated using ((select auth.uid()) = user_id)
with check ((select auth.uid()) = user_id);

drop policy if exists maaref_push_select_own on public.maaref_push_subscriptions;
create policy maaref_push_select_own on public.maaref_push_subscriptions
for select to authenticated using ((select auth.uid()) = user_id);
drop policy if exists maaref_push_insert_own on public.maaref_push_subscriptions;
create policy maaref_push_insert_own on public.maaref_push_subscriptions
for insert to authenticated with check ((select auth.uid()) = user_id);
drop policy if exists maaref_push_update_own on public.maaref_push_subscriptions;
create policy maaref_push_update_own on public.maaref_push_subscriptions
for update to authenticated using ((select auth.uid()) = user_id)
with check ((select auth.uid()) = user_id);
drop policy if exists maaref_push_delete_own on public.maaref_push_subscriptions;
create policy maaref_push_delete_own on public.maaref_push_subscriptions
for delete to authenticated using ((select auth.uid()) = user_id);

create or replace function public.mark_maaref_notification_read(p_notification_id uuid)
returns boolean
language plpgsql
security invoker
set search_path = ''
as $$
declare v_count integer;
begin
  update public.maaref_notifications
     set read_at = coalesce(read_at, now())
   where id = p_notification_id
     and user_id = (select auth.uid());
  get diagnostics v_count = row_count;
  return v_count > 0;
end;
$$;
revoke all on function public.mark_maaref_notification_read(uuid) from public, anon;
grant execute on function public.mark_maaref_notification_read(uuid) to authenticated;

create or replace function private.queue_maaref_notification(
  p_user_id uuid,
  p_event_key text,
  p_category text,
  p_title text,
  p_body text,
  p_target_path text,
  p_payload jsonb default '{}'::jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare v_id uuid;
begin
  if p_user_id is null then return null; end if;
  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  values (p_user_id,p_event_key,p_category,p_title,p_body,p_target_path,coalesce(p_payload,'{}'::jsonb))
  on conflict (user_id,event_key) do nothing
  returning id into v_id;
  if v_id is not null then
    insert into public.maaref_notification_jobs(notification_id,user_id,channel)
    values (v_id,p_user_id,'push'),(v_id,p_user_id,'whatsapp')
    on conflict (notification_id,channel) do nothing;
  end if;
  return v_id;
end;
$$;
revoke all on function private.queue_maaref_notification(uuid,text,text,text,text,text,jsonb) from public, anon, authenticated;

create or replace function private.notify_maaref_matching_providers()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare v_user_id uuid; v_org_name text;
begin
  if new.is_public is not true or new.status <> 'open' then return new; end if;
  for v_user_id in
    select distinct m.user_id
    from public.organizations o
    join public.memberships m on m.organization_id=o.id
    where o.id <> new.organization_id
      and m.user_id <> new.created_by
      and (
        (o.account_type='restaurant' and new.request_type='food_order')
        or (o.account_type='delivery_company' and new.request_type='delivery')
        or (o.account_type not in ('restaurant','delivery_company') and new.request_type not in ('food_order','delivery'))
      )
      and (
        (nullif(trim(coalesce(new.city,'')),'') is not null and nullif(trim(coalesce(o.city,'')),'') is not null
          and lower(trim(new.city))=lower(trim(o.city)))
        or (nullif(trim(coalesce(new.city,'')),'') is not null and exists (
          select 1 from unnest(coalesce(o.service_areas,'{}'::text[])) a
          where length(trim(a))>=2 and (
            lower(trim(new.city))=lower(trim(a))
            or lower(new.city) like '%'||lower(trim(a))||'%'
            or lower(trim(a)) like '%'||lower(trim(new.city))||'%'
          )
        ))
        or exists (
          select 1 from unnest(coalesce(o.specialties,'{}'::text[])) s
          where length(trim(s))>=2
            and (new.details ilike '%'||trim(s)||'%' or new.title ilike '%'||trim(s)||'%')
        )
      )
  loop
    perform private.queue_maaref_notification(
      v_user_id,
      'request:'||new.id::text,
      case when new.request_type='delivery' then 'delivery' else 'new_request' end,
      case when new.request_type='delivery' then 'طلب توصيل جديد مناسب لك' else 'طلب جديد مناسب لنشاطك' end,
      left(new.title||case when new.city is not null then ' · '||new.city else '' end,220),
      'provider.html#requests',
      jsonb_build_object('request_id',new.id,'request_type',new.request_type,'city',new.city)
    );
  end loop;
  return new;
end;
$$;
revoke all on function private.notify_maaref_matching_providers() from public, anon, authenticated;
drop trigger if exists maaref_notify_matching_providers_after_insert on public.service_requests;
create trigger maaref_notify_matching_providers_after_insert
after insert on public.service_requests
for each row execute function private.notify_maaref_matching_providers();

create or replace function private.notify_maaref_customer_new_offer()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare v_request record; v_user_id uuid;
begin
  select r.id,r.title,r.created_by,r.organization_id into v_request
  from public.service_requests r where r.id=new.request_id;
  if not found then return new; end if;
  for v_user_id in
    select distinct m.user_id from public.memberships m
    where m.organization_id=v_request.organization_id
  loop
    perform private.queue_maaref_notification(
      v_user_id,'offer:'||new.id::text,'new_offer',
      'وصلك عرض سعر جديد',
      left(coalesce(v_request.title,'طلبك')||case when new.price is not null then ' · '||new.price::text||' جنيه' else '' end,220),
      'customer.html#my-requests',
      jsonb_build_object('request_id',new.request_id,'offer_id',new.id)
    );
  end loop;
  return new;
end;
$$;
revoke all on function private.notify_maaref_customer_new_offer() from public, anon, authenticated;
drop trigger if exists maaref_notify_customer_new_offer_after_insert on public.offers;
create trigger maaref_notify_customer_new_offer_after_insert
after insert on public.offers
for each row execute function private.notify_maaref_customer_new_offer();

create or replace function private.notify_maaref_provider_offer_status()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare v_status_label text;
begin
  if new.status is not distinct from old.status then return new; end if;
  if new.status not in ('accepted','rejected') then return new; end if;
  v_status_label := case when new.status='accepted' then 'وافق العميل على عرضك' else 'العميل رفض عرضك' end;
  perform private.queue_maaref_notification(
    new.created_by,'offer-status:'||new.id::text||':'||new.status,
    'offer_status',v_status_label,
    'تم تحديث حالة عرضك. افتح حسابك لمراجعة التفاصيل.',
    'provider.html#offers',
    jsonb_build_object('request_id',new.request_id,'offer_id',new.id,'status',new.status)
  );
  return new;
end;
$$;
revoke all on function private.notify_maaref_provider_offer_status() from public, anon, authenticated;
drop trigger if exists maaref_notify_provider_offer_status_after_update on public.offers;
create trigger maaref_notify_provider_offer_status_after_update
after update of status on public.offers
for each row execute function private.notify_maaref_provider_offer_status();

do $$
begin
  if exists (select 1 from pg_publication where pubname='supabase_realtime') then
    begin alter publication supabase_realtime add table public.maaref_notifications;
    exception when duplicate_object then null; end;
  end if;
end $$;
