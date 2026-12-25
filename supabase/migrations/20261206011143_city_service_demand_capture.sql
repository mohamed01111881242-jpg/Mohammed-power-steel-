
create table if not exists public.city_service_requests (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references auth.users(id) on delete cascade,
  city text not null default 'العبور الجديدة',
  district text,
  category text not null check (category in ('صحة','طعام','صيانة','تعليم','تسوق','نقل','توصيل','ورش','عقارات','أخرى')),
  title text not null check (char_length(trim(title)) between 4 and 120),
  details text not null check (char_length(trim(details)) between 8 and 2000),
  contact_phone text,
  needed_by date,
  status text not null default 'new' check (status in ('new','reviewing','matched','closed','cancelled')),
  admin_note text,
  matched_organization_id uuid references public.organizations(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists city_service_requests_city_status_created_idx
  on public.city_service_requests(city,status,created_at desc);
create index if not exists city_service_requests_category_created_idx
  on public.city_service_requests(category,created_at desc);
alter table public.city_service_requests enable row level security;
revoke all on public.city_service_requests from anon, authenticated;
grant select on public.city_service_requests to authenticated;
drop policy if exists city_service_requests_customer_read on public.city_service_requests;
create policy city_service_requests_customer_read on public.city_service_requests
for select to authenticated using (customer_id = (select auth.uid()));
drop policy if exists city_service_requests_admin_read on public.city_service_requests;
create policy city_service_requests_admin_read on public.city_service_requests
for select to authenticated using ((select private.is_platform_admin()));

create or replace function public.city_submit_service_request(
  p_category text,
  p_title text,
  p_details text,
  p_district text default null,
  p_contact_phone text default null,
  p_needed_by date default null
) returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare v_id uuid;
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول أولاً'; end if;
  if p_category not in ('صحة','طعام','صيانة','تعليم','تسوق','نقل','توصيل','ورش','عقارات','أخرى') then
    raise exception 'نوع الخدمة غير صحيح';
  end if;
  if char_length(trim(coalesce(p_title,''))) not between 4 and 120 then raise exception 'اكتب عنواناً واضحاً للخدمة'; end if;
  if char_length(trim(coalesce(p_details,''))) not between 8 and 2000 then raise exception 'اكتب تفاصيل أكثر عن طلبك'; end if;
  insert into public.city_service_requests(customer_id,category,title,details,district,contact_phone,needed_by)
  values(auth.uid(),p_category,trim(p_title),trim(p_details),nullif(trim(coalesce(p_district,'')),''),nullif(trim(coalesce(p_contact_phone,'')),''),p_needed_by)
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.city_admin_list_service_requests(p_status text default null)
returns table(
  id uuid, customer_id uuid, customer_name text, customer_phone text,
  city text, district text, category text, title text, details text,
  contact_phone text, needed_by date, status text, admin_note text,
  created_at timestamptz, matched_organization_id uuid
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not (select private.is_platform_admin()) then raise exception 'غير مصرح'; end if;
  return query
  select r.id,r.customer_id,coalesce(p.full_name,'عميل معارف'),p.phone,
    r.city,r.district,r.category,r.title,r.details,r.contact_phone,r.needed_by,
    r.status,r.admin_note,r.created_at,r.matched_organization_id
  from public.city_service_requests r
  left join public.profiles p on p.id=r.customer_id
  where p_status is null or r.status=p_status
  order by r.created_at desc
  limit 500;
end;
$$;

create or replace function public.city_admin_set_request_status(
  p_request_id uuid,
  p_status text,
  p_admin_note text default null
) returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not (select private.is_platform_admin()) then raise exception 'غير مصرح'; end if;
  if p_status not in ('new','reviewing','matched','closed','cancelled') then raise exception 'حالة غير صحيحة'; end if;
  update public.city_service_requests
  set status=p_status,admin_note=nullif(trim(coalesce(p_admin_note,'')),''),updated_at=now()
  where id=p_request_id;
  return found;
end;
$$;

revoke all on function public.city_submit_service_request(text,text,text,text,text,date) from public, anon;
grant execute on function public.city_submit_service_request(text,text,text,text,text,date) to authenticated;
revoke all on function public.city_admin_list_service_requests(text) from public, anon;
grant execute on function public.city_admin_list_service_requests(text) to authenticated;
revoke all on function public.city_admin_set_request_status(uuid,text,text) from public, anon;
grant execute on function public.city_admin_set_request_status(uuid,text,text) to authenticated;
