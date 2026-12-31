-- Approval is fail-closed until the verified phone and every required document are approved.
create or replace function public.marsoul_admin_review_courier(
  p_courier_user_id uuid,
  p_decision text,
  p_note text default ''
) returns void
language plpgsql security definer set search_path=''
as $$
declare
  v_profile public.marsoul_courier_profiles%rowtype;
  v_doc_count integer;
  v_expected integer;
begin
  if not (select private.is_platform_admin()) then
    raise exception 'Platform admin access required' using errcode='42501';
  end if;
  if p_decision not in ('approved','suspended','rejected') then
    raise exception 'Invalid decision';
  end if;
  select * into v_profile
  from public.marsoul_courier_profiles
  where user_id=p_courier_user_id
  for update;
  if not found then raise exception 'Courier not found'; end if;

  if p_decision='approved' then
    if v_profile.email_verified_at is null then
      raise exception 'لا يمكن اعتماد المندوب قبل تأكيد البريد الإلكتروني';
    end if;
    v_expected:=case when v_profile.vehicle_type in ('سيارة','دراجة نارية') then 5 else 3 end;
    select count(*) into v_doc_count
    from public.marsoul_courier_documents d
    where d.courier_user_id=p_courier_user_id
      and d.review_status='approved';
    if v_doc_count<>v_expected or exists(
      select 1 from public.marsoul_courier_documents d
      where d.courier_user_id=p_courier_user_id and d.review_status<>'approved'
    ) then
      raise exception 'لا يمكن اعتماد المندوب قبل مراجعة واعتماد جميع المستندات المطلوبة';
    end if;
  end if;

  update public.marsoul_courier_profiles
  set approval_status=p_decision,
      reviewed_by=(select auth.uid()),
      reviewed_at=now(),
      review_note=left(coalesce(p_note,''),500),
      updated_at=now()
  where user_id=p_courier_user_id;

  if p_decision<>'approved' then
    update public.marsoul_courier_presence
    set is_available=false,updated_at=now()
    where courier_user_id=p_courier_user_id;
  end if;
end;
$$;
revoke all on function public.marsoul_admin_review_courier(uuid,text,text) from public,anon;
grant execute on function public.marsoul_admin_review_courier(uuid,text,text) to authenticated;
