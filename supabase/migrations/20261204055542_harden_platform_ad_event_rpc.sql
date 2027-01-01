
create or replace function private.record_platform_ad_event(
  p_campaign_id uuid,
  p_event_type text,
  p_visitor_key uuid
) returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_inserted integer;
begin
  if p_campaign_id is null or p_visitor_key is null or p_event_type not in ('impression','click') then return false; end if;
  if not exists (
    select 1 from public.platform_ad_campaigns c
    where c.id=p_campaign_id and c.status='active' and c.starts_at<=now() and c.ends_at>now()
  ) then return false; end if;
  insert into public.platform_ad_events(campaign_id,event_type,visitor_key,event_day)
  values(p_campaign_id,p_event_type,p_visitor_key,(now() at time zone 'UTC')::date)
  on conflict(campaign_id,event_type,visitor_key,event_day) do nothing;
  get diagnostics v_inserted = row_count;
  if v_inserted=1 then
    if p_event_type='impression' then
      update public.platform_ad_campaigns set impressions=impressions+1 where id=p_campaign_id;
    else
      update public.platform_ad_campaigns set clicks=clicks+1 where id=p_campaign_id;
    end if;
  end if;
  return v_inserted=1;
end;
$function$;
revoke all on function public.record_platform_ad_event(uuid,text,uuid) from public, anon, authenticated;
drop function public.record_platform_ad_event(uuid,text,uuid);
grant usage on schema private to anon, authenticated;
grant execute on function private.record_platform_ad_event(uuid,text,uuid) to anon, authenticated;
create function public.record_platform_ad_event(
  p_campaign_id uuid,
  p_event_type text,
  p_visitor_key uuid
) returns boolean
language sql
security invoker
set search_path = ''
as $function$
  select private.record_platform_ad_event(p_campaign_id,p_event_type,p_visitor_key);
$function$;
revoke all on function public.record_platform_ad_event(uuid,text,uuid) from public;
grant execute on function public.record_platform_ad_event(uuid,text,uuid) to anon, authenticated;
