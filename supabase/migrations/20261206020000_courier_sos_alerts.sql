-- Live SOS alerts for company and independent couriers.
create table if not exists public.courier_sos_alerts (
 id uuid primary key default gen_random_uuid(),
 courier_user_id uuid not null references auth.users(id) on delete cascade,
 courier_source text not null check (courier_source in ('company','platform')),
 organization_id uuid references public.organizations(id) on delete set null,
 latitude double precision not null check(latitude between -90 and 90),
 longitude double precision not null check(longitude between -180 and 180),
 details text not null default '',
 status text not null default 'open' check(status in ('open','acknowledged','resolved','false_alarm')),
 created_at timestamptz not null default now(),
 acknowledged_by uuid references auth.users(id),
 acknowledged_at timestamptz,
 resolution_note text,
 resolved_at timestamptz
);
create index if not exists courier_sos_alerts_status_created_idx on public.courier_sos_alerts(status,created_at desc);
alter table public.courier_sos_alerts enable row level security;
revoke all on public.courier_sos_alerts from anon,authenticated;

create or replace function public.create_courier_sos_alert(
 p_source text,p_organization_id uuid,p_latitude double precision,p_longitude double precision,p_details text default ''
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare v_alert uuid;v_org uuid;v_admin uuid;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if p_source not in ('company','platform') then raise exception 'نوع المندوب غير صالح'; end if;
 if p_latitude is null or p_longitude is null or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then
  raise exception 'تعذر تحديد موقعك؛ فعّل GPS وحاول مرة أخرى';
 end if;
 if p_source='company' then
  select m.organization_id into v_org from public.memberships m
  join public.organizations o on o.id=m.organization_id
  where m.user_id=auth.uid() and m.organization_id=p_organization_id and o.account_type='delivery_company' limit 1;
  if v_org is null then raise exception 'لا توجد عضوية شركة توصيل صالحة' using errcode='42501'; end if;
 else
  if not exists(select 1 from public.platform_courier_profiles p where p.user_id=auth.uid() and p.approval_status='approved') then
   raise exception 'حساب المندوب الحر غير معتمد' using errcode='42501';
  end if;
 end if;
 insert into public.courier_sos_alerts(courier_user_id,courier_source,organization_id,latitude,longitude,details)
 values(auth.uid(),p_source,v_org,p_latitude,p_longitude,left(coalesce(p_details,''),1000)) returning id into v_alert;
 for v_admin in
  select user_id from public.platform_admins
  union
  select user_id from public.platform_admin_staff where is_active=true
 loop
  perform private.queue_maaref_notification(v_admin,'courier_sos:'||v_alert::text||':'||v_admin::text,'courier_sos',
   'تنبيه طوارئ من مندوب معارف','تم إرسال تنبيه طوارئ من مندوب. افتح لوحة إدارة المناديب لمراجعة الموقع والتفاصيل.',
   'admin.html#couriers',jsonb_build_object('alert_id',v_alert,'courier_user_id',auth.uid()));
 end loop;
 return v_alert;
end;
$$;

create or replace function public.admin_list_courier_sos_alerts(p_open_only boolean default true)
returns table(alert_id uuid,courier_user_id uuid,courier_email text,courier_name text,courier_source text,organization_name text,latitude double precision,longitude double precision,details text,status text,created_at timestamptz,resolution_note text)
language plpgsql stable security definer set search_path=''
as $$
begin
 if auth.uid() is null or not private.is_platform_admin() then raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501'; end if;
 return query
 select a.id,a.courier_user_id,u.email::text,
  coalesce(cp.display_name,split_part(u.email,'@',1)),a.courier_source,o.name,
  a.latitude,a.longitude,a.details,a.status,a.created_at,a.resolution_note
 from public.courier_sos_alerts a
 join auth.users u on u.id=a.courier_user_id
 left join public.platform_courier_profiles cp on cp.user_id=a.courier_user_id
 left join public.organizations o on o.id=a.organization_id
 where not p_open_only or a.status in ('open','acknowledged')
 order by a.created_at desc limit 100;
end;
$$;

create or replace function public.admin_resolve_courier_sos_alert(p_alert_id uuid,p_status text,p_note text default '')
returns boolean
language plpgsql security definer set search_path=''
as $$
begin
 if auth.uid() is null or not private.is_platform_admin() then raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501'; end if;
 if p_status not in ('acknowledged','resolved','false_alarm') then raise exception 'حالة التنبيه غير صالحة'; end if;
 update public.courier_sos_alerts set status=p_status,
  acknowledged_by=coalesce(acknowledged_by,auth.uid()),
  acknowledged_at=coalesce(acknowledged_at,now()),
  resolution_note=left(coalesce(p_note,''),1000),
  resolved_at=case when p_status in ('resolved','false_alarm') then now() else null end
 where id=p_alert_id;
 if not found then raise exception 'تنبيه الطوارئ غير موجود'; end if;
 return true;
end;
$$;
revoke all on function public.create_courier_sos_alert(text,uuid,double precision,double precision,text) from public,anon;
revoke all on function public.admin_list_courier_sos_alerts(boolean) from public,anon;
revoke all on function public.admin_resolve_courier_sos_alert(uuid,text,text) from public,anon;
grant execute on function public.create_courier_sos_alert(text,uuid,double precision,double precision,text) to authenticated;
grant execute on function public.admin_list_courier_sos_alerts(boolean) to authenticated;
grant execute on function public.admin_resolve_courier_sos_alert(uuid,text,text) to authenticated;
