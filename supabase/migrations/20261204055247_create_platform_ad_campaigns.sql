
create table if not exists public.platform_ad_campaigns (
  id uuid primary key default gen_random_uuid(),
  title text not null check (char_length(btrim(title)) between 3 and 120),
  description text not null default '' check (char_length(description) <= 1200),
  media_type text not null default 'image' check (media_type in ('image','video','text')),
  image_url text,
  video_url text,
  target_section text not null default 'all',
  target_category text not null default 'all',
  target_city text not null default 'all',
  placement text not null default 'homepage' check (placement in ('homepage','section','category','all')),
  cta_label text not null default 'اعرف المزيد' check (char_length(cta_label) <= 40),
  cta_url text,
  status text not null default 'draft' check (status in ('draft','scheduled','active','paused','ended')),
  starts_at timestamptz not null default now(),
  ends_at timestamptz not null,
  priority integer not null default 0 check (priority between 0 and 1000),
  budget_egp numeric(12,2) check (budget_egp is null or budget_egp >= 0),
  billing_type text not null default 'none' check (billing_type in ('none','fixed','cpm','cpc')),
  impressions bigint not null default 0 check (impressions >= 0),
  clicks bigint not null default 0 check (clicks >= 0),
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint platform_ad_campaign_dates_check check (ends_at > starts_at),
  constraint platform_ad_campaign_media_check check (
    (media_type = 'image' and image_url is not null) or
    (media_type = 'video' and video_url is not null) or
    media_type = 'text'
  )
);

create index if not exists platform_ad_campaigns_active_window_idx
  on public.platform_ad_campaigns (status, starts_at, ends_at, priority desc);
create index if not exists platform_ad_campaigns_target_idx
  on public.platform_ad_campaigns (target_section, target_category, target_city);

alter table public.platform_ad_campaigns enable row level security;

drop policy if exists platform_ads_public_active_read on public.platform_ad_campaigns;
create policy platform_ads_public_active_read
  on public.platform_ad_campaigns for select to anon, authenticated
  using (status = 'active' and starts_at <= now() and ends_at > now());

drop policy if exists platform_ads_admin_all on public.platform_ad_campaigns;
create policy platform_ads_admin_all
  on public.platform_ad_campaigns for all to authenticated
  using (private.is_platform_admin())
  with check (private.is_platform_admin());

grant select on public.platform_ad_campaigns to anon, authenticated;
grant insert, update, delete on public.platform_ad_campaigns to authenticated;

create table if not exists public.platform_ad_events (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null references public.platform_ad_campaigns(id) on delete cascade,
  event_type text not null check (event_type in ('impression','click')),
  visitor_key uuid not null,
  event_day date not null default (now() at time zone 'UTC')::date,
  created_at timestamptz not null default now(),
  unique (campaign_id, event_type, visitor_key, event_day)
);
create index if not exists platform_ad_events_campaign_idx
  on public.platform_ad_events (campaign_id, event_day desc);
alter table public.platform_ad_events enable row level security;
revoke all on public.platform_ad_events from anon, authenticated;

create or replace function public.record_platform_ad_event(
  p_campaign_id uuid,
  p_event_type text,
  p_visitor_key uuid
) returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_inserted integer;
begin
  if p_campaign_id is null or p_visitor_key is null or p_event_type not in ('impression','click') then
    return false;
  end if;
  if not exists (
    select 1 from public.platform_ad_campaigns c
    where c.id = p_campaign_id and c.status = 'active'
      and c.starts_at <= now() and c.ends_at > now()
  ) then
    return false;
  end if;
  insert into public.platform_ad_events(campaign_id,event_type,visitor_key,event_day)
  values (p_campaign_id,p_event_type,p_visitor_key,(now() at time zone 'UTC')::date)
  on conflict (campaign_id,event_type,visitor_key,event_day) do nothing;
  get diagnostics v_inserted = row_count;
  if v_inserted = 1 then
    if p_event_type = 'impression' then
      update public.platform_ad_campaigns set impressions = impressions + 1 where id = p_campaign_id;
    else
      update public.platform_ad_campaigns set clicks = clicks + 1 where id = p_campaign_id;
    end if;
  end if;
  return v_inserted = 1;
end;
$function$;

revoke all on function public.record_platform_ad_event(uuid,text,uuid) from public;
grant execute on function public.record_platform_ad_event(uuid,text,uuid) to anon, authenticated;
