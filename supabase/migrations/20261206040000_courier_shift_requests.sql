-- One-off courier extra-shift and swap requests with counterpart consent and admin review.
create table if not exists public.courier_shift_requests (
 id uuid primary key default gen_random_uuid(),
 requester_user_id uuid not null references auth.users(id) on delete cascade,
 counterpart_user_id uuid references auth.users(id) on delete set null,
 courier_source text not null check(courier_source in ('company','platform')),
 organization_id uuid references public.organizations(id) on delete set null,
 request_type text not null check(request_type in ('extra_shift','swap_shift')),
 starts_at timestamptz not null,
 ends_at timestamptz not null,
 note text not null default '',
 status text not null default 'pending_admin' check(status in ('pending_counterpart','pending_admin','approved','rejected','cancelled')),
 counterpart_responded_at timestamptz,
 reviewed_by uuid references auth.users(id),
 reviewed_at timestamptz,
 review_note text,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check(ends_at>starts_at),
 check(ends_at-starts_at<=interval '16 hours'),
 check(requester_user_id is distinct from counterpart_user_id)
);
create index if not exists courier_shift_requests_user_idx on public.courier_shift_requests(requester_user_id,created_at desc);
create index if not exists courier_shift_requests_counterpart_idx on public.courier_shift_requests(counterpart_user_id,status,created_at desc);
alter table public.courier_shift_requests enable row level security;
revoke all on public.courier_shift_requests from anon,authenticated;

create or replace function public.create_courier_shift_request(
 p_source text,p_organization_id uuid,p_request_type text,p_starts_at timestamptz,p_ends_at timestamptz,
 p_counterpart_email text default null,p_note text default ''
) returns uuid
language plpgsql security definer set search_path=''
as $shift_create$
declare v_user uuid:=auth.uid();v_org uuid;v_counterpart uuid;v_status text;v_request_id uuid;v_admin uuid;
begin
 if v_user is null then raise exception 'يجب تسجيل الدخول'; end if;
 if p_source not in ('company','platform') or p_request_type not in ('extra_shift','swap_shift') then raise exception 'نوع طلب الوردية غير صالح'; end if;
 if p_starts_at<=now() or p_ends_at<=p_starts_at or p_ends_at-p_starts_at>interval '16 hours' then raise exception 'حدد موعدًا مستقبليًا صحيحًا لا يتجاوز 16 ساعة'; end if;
 if p_source='company' then
  select m.organization_id into v_org from public.memberships m join public.organizations o on o.id=m.organization_id
  where m.user_id=v_user and m.organization_id=p_organization_id and o.account_type='delivery_company' limit 1;
  if v_org is null then raise exception 'عضوية شركة التوصيل غير متاحة' using errcode='42501'; end if;
 else
  if not exists(select 1 from public.platform_courier_profiles p where p.user_id=v_user and p.approval_status='approved') then
   raise exception 'يجب اعتماد ملف المندوب الحر أولًا' using errcode='42501';
  end if;
 end if;
 if p_request_type='swap_shift' then
  if nullif(trim(coalesce(p_counterpart_email,'')),'') is null then raise exception 'أدخل بريد المندوب الذي تريد تبديل الوردية معه'; end if;
  select id into v_counterpart from auth.users where lower(email)=lower(trim(p_counterpart_email)) limit 1;
  if v_counterpart is null or v_counterpart=v_user then raise exception 'لم يتم العثور على مندوب آخر بهذا البريد'; end if;
  if p_source='company' then
   if not exists(select 1 from public.memberships m where m.user_id=v_counterpart and m.organization_id=v_org)
    or not exists(select 1 from public.delivery_courier_presence p where p.user_id=v_counterpart and p.organization_id=v_org) then
    raise exception 'المندوب الآخر ليس ضمن نفس شركة التوصيل' using errcode='42501';
   end if;
  else
   if not exists(select 1 from public.platform_courier_profiles p where p.user_id=v_counterpart and p.approval_status='approved') then
    raise exception 'المندوب الآخر غير معتمد ضمن فريق معارف الحر' using errcode='42501';
   end if;
  end if;
  v_status:='pending_counterpart';
 else
  v_status:='pending_admin';
 end if;
 insert into public.courier_shift_requests(requester_user_id,counterpart_user_id,courier_source,organization_id,request_type,starts_at,ends_at,note,status)
 values(v_user,v_counterpart,p_source,v_org,p_request_type,p_starts_at,p_ends_at,left(trim(coalesce(p_note,'')),1000),v_status)
 returning id into v_request_id;
 if v_counterpart is not null then
  perform private.queue_maaref_notification(v_counterpart,'courier_shift_swap:'||v_request_id::text,'courier_shift',
   'طلب تبديل وردية','مندوب آخر يطلب موافقتك على تبديل وردية. افتح تطبيق المندوب لمراجعة الطلب.','courier.html',jsonb_build_object('shift_request_id',v_request_id));
 end if;
 for v_admin in select user_id from public.platform_admins loop
  perform private.queue_maaref_notification(v_admin,'courier_shift_new:'||v_request_id::text||':'||v_admin::text,'courier_shift',
   'طلب وردية جديد','وصل طلب وردية جديد إلى لوحة إدارة المناديب للمراجعة.','admin.html#couriers',jsonb_build_object('shift_request_id',v_request_id));
 end loop;
 return v_request_id;
end;
$shift_create$;

create or replace function public.list_my_courier_shift_requests()
returns table(request_id uuid,requester_user_id uuid,counterpart_user_id uuid,courier_source text,organization_id uuid,request_type text,starts_at timestamptz,ends_at timestamptz,note text,status text,review_note text,created_at timestamptz,is_counterpart boolean)
language sql stable security definer set search_path=''
as $$
 select s.id,s.requester_user_id,s.counterpart_user_id,s.courier_source,s.organization_id,s.request_type,s.starts_at,s.ends_at,s.note,s.status,s.review_note,s.created_at,
  s.counterpart_user_id=(select auth.uid())
 from public.courier_shift_requests s
 where s.requester_user_id=(select auth.uid()) or s.counterpart_user_id=(select auth.uid())
 order by s.created_at desc limit 50;
$$;

create or replace function public.respond_courier_shift_swap(p_request_id uuid,p_accept boolean)
returns boolean
language plpgsql security definer set search_path=''
as $$
declare v_requester uuid;v_admin uuid;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 select requester_user_id into v_requester from public.courier_shift_requests
 where id=p_request_id and counterpart_user_id=auth.uid() and status='pending_counterpart' for update;
 if v_requester is null then raise exception 'طلب التبديل غير موجود أو لم يعد بانتظار موافقتك'; end if;
 update public.courier_shift_requests set status=case when p_accept then 'pending_admin' else 'rejected' end,
  counterpart_responded_at=now(),updated_at=now(),review_note=case when p_accept then 'وافق المندوب الآخر؛ بانتظار مراجعة الإدارة' else 'رفض المندوب الآخر التبديل' end
 where id=p_request_id;
 perform private.queue_maaref_notification(v_requester,'courier_shift_swap_response:'||p_request_id::text,'courier_shift',
  case when p_accept then 'تمت الموافقة على تبديل الوردية' else 'تم رفض تبديل الوردية' end,
  case when p_accept then 'وافق المندوب الآخر؛ الطلب الآن بانتظار مراجعة الإدارة.' else 'المندوب الآخر لم يوافق على التبديل.' end,
  'courier.html',jsonb_build_object('shift_request_id',p_request_id,'accepted',p_accept));
 if p_accept then
  for v_admin in select user_id from public.platform_admins loop
   perform private.queue_maaref_notification(v_admin,'courier_shift_swap_accepted:'||p_request_id::text||':'||v_admin::text,'courier_shift',
    'موافقة على تبديل وردية','وافق المندوب الآخر؛ طلب التبديل جاهز لمراجعة الإدارة.','admin.html#couriers',jsonb_build_object('shift_request_id',p_request_id));
  end loop;
 end if;
 return true;
end;
$$;

create or replace function public.admin_list_courier_shift_requests(p_status text default null)
returns table(request_id uuid,requester_email text,counterpart_email text,courier_source text,organization_name text,request_type text,starts_at timestamptz,ends_at timestamptz,note text,status text,review_note text,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
begin
 if auth.uid() is null or not private.is_platform_admin() then raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501'; end if;
 return query
 select s.id,u.email::text,cu.email::text,s.courier_source,o.name,s.request_type,s.starts_at,s.ends_at,s.note,s.status,s.review_note,s.created_at
 from public.courier_shift_requests s join auth.users u on u.id=s.requester_user_id
 left join auth.users cu on cu.id=s.counterpart_user_id left join public.organizations o on o.id=s.organization_id
 where p_status is null or s.status=p_status order by s.created_at desc limit 200;
end;
$$;

create or replace function public.admin_review_courier_shift_request(p_request_id uuid,p_decision text,p_note text default '')
returns boolean
language plpgsql security definer set search_path=''
as $$
declare v_user uuid;v_counterpart uuid;
begin
 if auth.uid() is null or not private.is_platform_admin() then raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501'; end if;
 if p_decision not in ('approved','rejected') then raise exception 'قرار الوردية غير صالح'; end if;
 select requester_user_id,counterpart_user_id into v_user,v_counterpart from public.courier_shift_requests where id=p_request_id and status='pending_admin' for update;
 if v_user is null then raise exception 'طلب الوردية غير موجود أو لم يكتمل مسار الموافقة'; end if;
 update public.courier_shift_requests set status=p_decision,reviewed_by=auth.uid(),reviewed_at=now(),review_note=left(trim(coalesce(p_note,'')),1000),updated_at=now() where id=p_request_id;
 perform private.queue_maaref_notification(v_user,'courier_shift_decision:'||p_request_id::text,'courier_shift',
  case when p_decision='approved' then 'تمت الموافقة على طلب الوردية' else 'تم رفض طلب الوردية' end,
  coalesce(nullif(trim(p_note),''),'تم تحديث حالة طلب الوردية.'),'courier.html',jsonb_build_object('shift_request_id',p_request_id,'status',p_decision));
 if v_counterpart is not null then
  perform private.queue_maaref_notification(v_counterpart,'courier_shift_decision_other:'||p_request_id::text,'courier_shift',
   'تحديث طلب تبديل الوردية','تم تحديث حالة طلب تبديل الوردية.','courier.html',jsonb_build_object('shift_request_id',p_request_id,'status',p_decision));
 end if;
 return true;
end;
$$;

revoke all on function public.create_courier_shift_request(text,uuid,text,timestamptz,timestamptz,text,text) from public,anon;
revoke all on function public.list_my_courier_shift_requests() from public,anon;
revoke all on function public.respond_courier_shift_swap(uuid,boolean) from public,anon;
revoke all on function public.admin_list_courier_shift_requests(text) from public,anon;
revoke all on function public.admin_review_courier_shift_request(uuid,text,text) from public,anon;
grant execute on function public.create_courier_shift_request(text,uuid,text,timestamptz,timestamptz,text,text) to authenticated;
grant execute on function public.list_my_courier_shift_requests() to authenticated;
grant execute on function public.respond_courier_shift_swap(uuid,boolean) to authenticated;
grant execute on function public.admin_list_courier_shift_requests(text) to authenticated;
grant execute on function public.admin_review_courier_shift_request(uuid,text,text) to authenticated;
