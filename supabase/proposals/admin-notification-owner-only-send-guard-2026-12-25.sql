-- Proposal only: restrict platform-wide notification sends to the platform owner/admin.
-- Live inspection found no active staff permission keys and no staff-management UI.
-- Therefore do NOT invent notifications.manage or grant broadcast rights via reports.read.
-- This preserves the deployed recipient/job flow, hardens the authorization gate, and closes
-- NULL validation gaps for target type and sector discovered during read-only review.
-- Do not apply to production until reviewed and tested in an isolated database.

begin;

create or replace function public.admin_send_platform_notification(
 p_target_type text,
 p_user_id uuid,
 p_sector text,
 p_title text,
 p_body text,
 p_target_path text default '/'::text,
 p_channels text[] default array['in_app'::text]
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
 v_users uuid[];
 v_user_count integer:=0;
 v_notifications integer:=0;
 v_push_jobs integer:=0;
 v_whatsapp_jobs integer:=0;
 v_path text;
 v_batch_id uuid:=gen_random_uuid();
begin
 -- Sending a platform-wide or sector-wide notification is a privileged write action.
 -- The owner-only guard prevents a reports.read staff permission from authorizing sends.
 if not coalesce(private.is_platform_admin(),false) then
  raise exception 'غير مصرح لك بإرسال الإشعارات';
 end if;

 if p_target_type is null or p_target_type not in ('all','sector','user') then raise exception 'نوع المستلمين غير صحيح'; end if;
 if length(trim(coalesce(p_title,''))) not between 2 and 140 then raise exception 'عنوان الإشعار مطلوب (2 إلى 140 حرفًا)'; end if;
 if length(trim(coalesce(p_body,''))) not between 2 and 1200 then raise exception 'نص الإشعار مطلوب (2 إلى 1200 حرف)'; end if;
 if p_target_type='user' and p_user_id is null then raise exception 'اختر مستخدمًا محددًا'; end if;
 if p_target_type='sector' and (p_sector is null or p_sector not in ('customer','provider','restaurant','courier','delivery_company')) then raise exception 'الفئة المستهدفة غير صحيحة'; end if;
 if coalesce(array_length(p_channels,1),0)=0 or exists(select 1 from unnest(p_channels) c where c not in ('in_app','push','whatsapp')) then raise exception 'قنوات الإرسال غير صحيحة'; end if;

 v_path:=coalesce(nullif(trim(p_target_path),''),'/');
 if not ((v_path like '/%' and v_path not like '//%') or v_path like './%' or v_path like '#%') then raise exception 'رابط الإشعار يجب أن يكون داخل المنصة'; end if;

 if p_target_type='user' then
  select array_agg(u.id) into v_users from auth.users u where u.id=p_user_id;
 elsif p_target_type='all' then
  select coalesce(array_agg(u.id),array[]::uuid[]) into v_users from auth.users u
  where not exists(select 1 from public.platform_admins a where a.user_id=u.id)
    and not exists(select 1 from public.platform_admin_staff s where s.user_id=u.id and s.is_active=true);
 elsif p_sector='customer' then
  select coalesce(array_agg(distinct p.id),array[]::uuid[]) into v_users from public.profiles p join auth.users u on u.id=p.id
  where not exists(select 1 from public.memberships m where m.user_id=p.id)
    and not exists(select 1 from public.platform_courier_profiles cp where cp.user_id=p.id)
    and not exists(select 1 from public.delivery_courier_profiles dcp where dcp.courier_user_id=p.id);
 elsif p_sector='provider' then
  select coalesce(array_agg(distinct m.user_id),array[]::uuid[]) into v_users from public.memberships m join public.organizations o on o.id=m.organization_id
  where o.account_type in ('company','contractor','workshop','factory','professional','supplier');
 elsif p_sector='restaurant' then
  select coalesce(array_agg(distinct m.user_id),array[]::uuid[]) into v_users from public.memberships m join public.organizations o on o.id=m.organization_id where o.account_type='restaurant';
 elsif p_sector='delivery_company' then
  select coalesce(array_agg(distinct m.user_id),array[]::uuid[]) into v_users from public.memberships m join public.organizations o on o.id=m.organization_id where o.account_type='delivery_company';
 elsif p_sector='courier' then
  select coalesce(array_agg(x.user_id),array[]::uuid[]) into v_users from (
   select cp.user_id from public.platform_courier_profiles cp
   union select dcp.courier_user_id from public.delivery_courier_profiles dcp
  ) x;
 end if;

 v_users:=coalesce(v_users,array[]::uuid[]);
 v_user_count:=cardinality(v_users);
 if v_user_count=0 then
  return jsonb_build_object('success',true,'recipient_count',0,'notification_count',0,'push_jobs',0,'whatsapp_jobs',0);
 end if;

 with inserted as (
  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  select uid,'admin:'||gen_random_uuid()::text,'system',trim(p_title),trim(p_body),v_path,
   jsonb_build_object('source','admin','batch_id',v_batch_id::text,'target_type',p_target_type,'sector',p_sector)
  from unnest(v_users) uid returning id,user_id
 ) select count(*) into v_notifications from inserted;

 if 'push'=any(p_channels) then
  insert into public.maaref_notification_jobs(notification_id,user_id,channel,status,next_attempt_at)
  select n.id,n.user_id,'push','pending',now() from public.maaref_notifications n
  join public.maaref_notification_preferences pref on pref.user_id=n.user_id and pref.push_enabled=true
  where n.payload->>'batch_id'=v_batch_id::text on conflict(notification_id,channel) do nothing;
  get diagnostics v_push_jobs=row_count;
 end if;

 if 'whatsapp'=any(p_channels) then
  insert into public.maaref_notification_jobs(notification_id,user_id,channel,status,next_attempt_at)
  select n.id,n.user_id,'whatsapp','pending',now() from public.maaref_notifications n
  join public.maaref_notification_preferences pref on pref.user_id=n.user_id and pref.whatsapp_enabled=true
   and pref.whatsapp_consent_at is not null and nullif(pref.whatsapp_phone,'') is not null
  where n.payload->>'batch_id'=v_batch_id::text on conflict(notification_id,channel) do nothing;
  get diagnostics v_whatsapp_jobs=row_count;
 end if;

 return jsonb_build_object('success',true,'batch_id',v_batch_id,'recipient_count',v_user_count,'notification_count',v_notifications,'push_jobs',v_push_jobs,'whatsapp_jobs',v_whatsapp_jobs);
end;
$function$;

commit;
