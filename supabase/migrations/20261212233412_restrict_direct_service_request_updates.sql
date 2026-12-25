-- Remove direct client-side status changes on requests.
-- Customer edits and cancellations are now performed only through guarded RPCs.
revoke update on table public.service_requests from public, anon, authenticated;

create or replace function public.customer_cancel_service_request(p_request_id uuid)
returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_user_id uuid := (select auth.uid());
  v_request_id uuid;
begin
  if v_user_id is null then
    raise exception 'يجب تسجيل الدخول لإلغاء الطلب.' using errcode = '42501';
  end if;

  select sr.id into v_request_id
  from public.service_requests sr
  where sr.id = p_request_id
    and sr.created_by = v_user_id
    and sr.status = 'open'
    and private.has_org_role(sr.organization_id,array['owner','admin','manager'])
  for update;

  if v_request_id is null then
    raise exception 'لا يمكن إلغاء هذا الطلب؛ ربما تغيرت حالته أو لا تملك صلاحية إدارته.' using errcode = '42501';
  end if;

  if exists (
    select 1 from public.offers o
    where o.request_id = v_request_id and o.status = 'accepted'
  ) then
    raise exception 'لا يمكن إلغاء الطلب بعد قبول عرض. تواصل مع مقدم الخدمة لإدارة الاتفاق.' using errcode = '55000';
  end if;

  update public.service_requests
  set status = 'cancelled', updated_at = now()
  where id = v_request_id;

  return v_request_id;
end;
$function$;

create or replace function public.customer_update_service_request(
  p_request_id uuid,
  p_details text,
  p_city text,
  p_budget_min numeric default null,
  p_budget_max numeric default null
)
returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_user_id uuid := (select auth.uid());
  v_request_id uuid;
begin
  if v_user_id is null then
    raise exception 'يجب تسجيل الدخول لتعديل الطلب.' using errcode = '42501';
  end if;
  if nullif(btrim(coalesce(p_details,'')), '') is null then
    raise exception 'اكتب تفاصيل الطلب قبل الحفظ.' using errcode = '22023';
  end if;
  if nullif(btrim(coalesce(p_city,'')), '') is null then
    raise exception 'حدد المدينة أو المنطقة.' using errcode = '22023';
  end if;
  if p_budget_min is not null and p_budget_min < 0 then
    raise exception 'الحد الأدنى للميزانية لا يمكن أن يكون سالبًا.' using errcode = '22023';
  end if;
  if p_budget_max is not null and p_budget_max < 0 then
    raise exception 'الحد الأقصى للميزانية لا يمكن أن يكون سالبًا.' using errcode = '22023';
  end if;
  if p_budget_min is not null and p_budget_max is not null and p_budget_min > p_budget_max then
    raise exception 'الميزانية من غير الممكن أن تكون أكبر من إلى.' using errcode = '22023';
  end if;

  select sr.id into v_request_id
  from public.service_requests sr
  where sr.id = p_request_id
    and sr.created_by = v_user_id
    and sr.status = 'open'
    and private.has_org_role(sr.organization_id,array['owner','admin','manager'])
  for update;

  if v_request_id is null then
    raise exception 'لا يمكن تعديل هذا الطلب؛ ربما تغيرت حالته أو لا تملك صلاحية إدارته.' using errcode = '42501';
  end if;

  if exists (
    select 1 from public.offers o
    where o.request_id = v_request_id and o.status = 'accepted'
  ) then
    raise exception 'لا يمكن تعديل الطلب بعد قبول عرض. راجع الاتفاق مع مقدم الخدمة.' using errcode = '55000';
  end if;

  update public.service_requests
  set details = btrim(p_details),
      city = btrim(p_city),
      budget_min = p_budget_min,
      budget_max = p_budget_max,
      updated_at = now()
  where id = v_request_id;

  return v_request_id;
end;
$function$;

revoke all on function public.customer_cancel_service_request(uuid) from public, anon;
grant execute on function public.customer_cancel_service_request(uuid) to authenticated;
revoke all on function public.customer_update_service_request(uuid,text,text,numeric,numeric) from public, anon;
grant execute on function public.customer_update_service_request(uuid,text,text,numeric,numeric) to authenticated;