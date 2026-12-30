-- Secure multi-step Marsoul courier onboarding.
-- Private document storage; application submission requires a verified Auth phone.
alter table public.marsoul_courier_profiles
  add column if not exists phone_verified_at timestamptz,
  add column if not exists application_submitted_at timestamptz;

create table if not exists public.marsoul_courier_documents (
  id uuid primary key default gen_random_uuid(),
  courier_user_id uuid not null references public.marsoul_courier_profiles(user_id) on delete cascade,
  document_type text not null check (document_type in ('id_front','id_back','personal_photo','driving_license','vehicle_registration')),
  bucket_id text not null default 'marsoul-courier-documents' check (bucket_id = 'marsoul-courier-documents'),
  storage_path text not null unique,
  original_file_name text not null check (length(original_file_name) between 1 and 180),
  mime_type text not null check (mime_type in ('image/jpeg','image/png','application/pdf')),
  size_bytes bigint not null check (size_bytes between 1 and 5242880),
  review_status text not null default 'pending' check (review_status in ('pending','approved','rejected')),
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz,
  review_note text not null default '',
  created_at timestamptz not null default now(),
  unique(courier_user_id, document_type)
);

alter table public.marsoul_courier_documents enable row level security;
revoke all on public.marsoul_courier_documents from anon, authenticated;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('marsoul-courier-documents','marsoul-courier-documents',false,5242880,
  array['image/jpeg','image/png','application/pdf'])
on conflict(id) do update set
  public=false,
  file_size_limit=5242880,
  allowed_mime_types=array['image/jpeg','image/png','application/pdf'];

create policy marsoul_courier_docs_insert_own
on storage.objects for insert to authenticated
with check (
  bucket_id='marsoul-courier-documents'
  and (storage.foldername(name))[1]=(select auth.uid())::text
);

create policy marsoul_courier_docs_read_own_or_admin
on storage.objects for select to authenticated
using (
  bucket_id='marsoul-courier-documents'
  and (
    (storage.foldername(name))[1]=(select auth.uid())::text
    or (select private.is_platform_admin())
  )
);

create policy marsoul_courier_docs_delete_own_pending
on storage.objects for delete to authenticated
using (
  bucket_id='marsoul-courier-documents'
  and (storage.foldername(name))[1]=(select auth.uid())::text
  and exists (
    select 1 from public.marsoul_courier_documents d
    where d.storage_path=storage.objects.name
      and d.courier_user_id=(select auth.uid())
      and d.review_status='pending'
  )
);

create or replace function public.marsoul_submit_courier_application(
  p_display_name text,
  p_phone text,
  p_vehicle_type text,
  p_service_cities text[],
  p_documents jsonb
) returns jsonb
language plpgsql security definer set search_path=''
as $$
declare
  v_user uuid := (select auth.uid());
  v_auth_phone text;
  v_verified_at timestamptz;
  v_required text[];
  v_doc jsonb;
  v_count integer := 0;
  v_status text;
  v_path text;
  v_type text;
  v_mime text;
  v_size bigint;
  v_name text;
begin
  if v_user is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  if length(trim(coalesce(p_display_name,''))) < 3
     or length(regexp_replace(coalesce(p_phone,''),'[^0-9]','','g')) < 10
     or coalesce(p_vehicle_type,'') not in ('دراجة نارية','سيارة','دراجة','أخرى')
     or coalesce(array_length(p_service_cities,1),0) < 1
     or coalesce(array_length(p_service_cities,1),0) > 10 then
    raise exception 'راجع الاسم والهاتف ونوع المركبة ومناطق العمل';
  end if;

  select u.phone,u.phone_confirmed_at into v_auth_phone,v_verified_at
  from auth.users u where u.id=v_user;
  if v_auth_phone is null or v_verified_at is null
     or regexp_replace(v_auth_phone,'[^0-9]','','g') <> regexp_replace(p_phone,'[^0-9]','','g') then
    raise exception 'يجب تأكيد رقم الهاتف بهذا الحساب قبل إرسال الطلب' using errcode='42501';
  end if;

  if not exists(select 1 from unnest(p_service_cities) c where length(trim(c)) between 2 and 60) then
    raise exception 'أدخل منطقة عمل صحيحة واحدة على الأقل';
  end if;

  v_required := array['id_front','id_back','personal_photo'];
  if p_vehicle_type in ('دراجة نارية','سيارة') then
    v_required := array_append(v_required,'driving_license');
    v_required := array_append(v_required,'vehicle_registration');
  end if;
  if jsonb_typeof(coalesce(p_documents,'null'::jsonb)) <> 'array' then
    raise exception 'أكمل المستندات المطلوبة قبل إرسال الطلب';
  end if;
  if jsonb_array_length(p_documents) <> cardinality(v_required) then
    raise exception 'أكمل المستندات المطلوبة قبل إرسال الطلب';
  end if;

  for v_doc in select value from jsonb_array_elements(p_documents) as x(value) loop
    v_type := v_doc->>'document_type';
    v_path := v_doc->>'storage_path';
    v_mime := v_doc->>'mime_type';
    v_size := nullif(v_doc->>'size_bytes','')::bigint;
    v_name := left(coalesce(v_doc->>'original_file_name',''),180);
    if not (v_type = any(v_required))
       or v_path is null
       or split_part(v_path,'/',1) <> v_user::text
       or coalesce(v_mime,'') not in ('image/jpeg','image/png','application/pdf')
       or v_size is null or v_size < 1 or v_size > 5242880
       or length(v_name) < 1 then
      raise exception 'بيانات أحد المستندات غير صالحة';
    end if;
    if not exists (
      select 1 from storage.objects o
      where o.bucket_id='marsoul-courier-documents' and o.name=v_path
        and coalesce((o.metadata->>'size')::bigint,-1)=v_size
        and coalesce(o.metadata->>'mimetype','')=v_mime
    ) then
      raise exception 'تعذر العثور على ملف مرفوع بأمان؛ أعد رفع المستند';
    end if;
    v_count := v_count + 1;
  end loop;

  if (select count(distinct x->>'document_type') from jsonb_array_elements(p_documents) x) <> cardinality(v_required)
     or exists(select 1 from unnest(v_required) r where not exists(
       select 1 from jsonb_array_elements(p_documents) x where x->>'document_type'=r
     )) then
    raise exception 'المستندات المطلوبة غير مكتملة أو مكررة';
  end if;

  insert into public.marsoul_courier_profiles(
    user_id,display_name,phone,vehicle_type,service_cities,phone_verified_at,application_submitted_at
  ) values (
    v_user,trim(p_display_name),trim(p_phone),p_vehicle_type,
    (select array_agg(distinct trim(c)) from unnest(p_service_cities) c where length(trim(c)) between 2 and 60),
    v_verified_at,now()
  )
  on conflict(user_id) do update set
    display_name=excluded.display_name,
    phone=excluded.phone,
    vehicle_type=excluded.vehicle_type,
    service_cities=excluded.service_cities,
    phone_verified_at=excluded.phone_verified_at,
    application_submitted_at=now(),
    approval_status='pending',
    updated_at=now()
  where public.marsoul_courier_profiles.approval_status in ('pending','rejected');

  select approval_status into v_status
  from public.marsoul_courier_profiles where user_id=v_user;
  if v_status is distinct from 'pending' then
    raise exception 'لا يمكن تعديل طلب مندوب معتمد أو موقوف';
  end if;

  delete from public.marsoul_courier_documents
  where courier_user_id=v_user and review_status in ('pending','rejected');

  for v_doc in select value from jsonb_array_elements(p_documents) loop
    insert into public.marsoul_courier_documents(
      courier_user_id,document_type,storage_path,original_file_name,mime_type,size_bytes
    ) values (
      v_user,v_doc->>'document_type',v_doc->>'storage_path',
      left(v_doc->>'original_file_name',180),v_doc->>'mime_type',(v_doc->>'size_bytes')::bigint
    );
  end loop;

  return jsonb_build_object(
    'approval_status','pending',
    'documents_received',v_count,
    'phone_verified',true,
    'submitted_at',now()
  );
end;
$$;

revoke all on function public.marsoul_submit_courier_application(text,text,text,text[],jsonb) from public,anon;
grant execute on function public.marsoul_submit_courier_application(text,text,text,text[],jsonb) to authenticated;

-- The legacy profile-only RPC would bypass the new verified-phone/document gate.
revoke all on function public.marsoul_register_courier(text,text,text,text[]) from public,anon,authenticated;
