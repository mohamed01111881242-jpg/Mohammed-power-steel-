-- Enforce approval at the database boundary for both courier types.
-- Previously accepted active tasks may be completed safely after suspension;
-- no new offers or new assignments may be accepted.
begin;

create or replace function public.enforce_delivery_company_courier_platform_approval()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_account_type text;
  v_approval text;
  v_company_status text;
begin
  if tg_table_name = 'delivery_courier_presence' then
    select o.account_type, m.courier_platform_approval_status, cp.company_status
      into v_account_type, v_approval, v_company_status
    from public.organizations o
    left join public.memberships m
      on m.organization_id = o.id
     and m.user_id = new.user_id
     and m.member_role = 'staff'
    left join public.delivery_courier_profiles cp
      on cp.organization_id = o.id
     and cp.courier_user_id = new.user_id
    where o.id = new.organization_id;

    if v_account_type = 'delivery_company'
       and new.is_available
       and (v_approval is distinct from 'approved'
         or v_company_status is distinct from 'active') then
      raise exception 'مندوب شركة التوصيل يحتاج موافقة الشركة واعتماد إدارة معارف قبل تفعيل التوفر'
        using errcode = '42501';
    end if;
    return new;
  end if;

  select o.account_type, m.courier_platform_approval_status, cp.company_status
    into v_account_type, v_approval, v_company_status
  from public.organizations o
  left join public.memberships m
    on m.organization_id = o.id
   and m.user_id = new.courier_user_id
   and m.member_role = 'staff'
  left join public.delivery_courier_profiles cp
    on cp.organization_id = o.id
   and cp.courier_user_id = new.courier_user_id
  where o.id = new.provider_organization_id;

  if v_account_type = 'delivery_company'
     and (v_approval is distinct from 'approved'
       or v_company_status is distinct from 'active')
     and new.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer','delivered') then
    if tg_op = 'INSERT'
       or old.courier_user_id is distinct from new.courier_user_id
       or old.provider_organization_id is distinct from new.provider_organization_id
       or old.status not in ('accepted','heading_to_pickup','picked_up','heading_to_customer')
       or new.status not in ('accepted','heading_to_pickup','picked_up','heading_to_customer','delivered','failed') then
      raise exception 'مندوب شركة التوصيل لا يمكنه بدء أو قبول مهام جديدة قبل موافقة الشركة واعتماد إدارة معارف'
        using errcode = '42501';
    end if;
  end if;
  return new;
end;
$function$;

drop trigger if exists delivery_company_courier_platform_approval_presence
  on public.delivery_courier_presence;
create trigger delivery_company_courier_platform_approval_presence
before insert or update of is_available, organization_id, user_id
on public.delivery_courier_presence
for each row execute function public.enforce_delivery_company_courier_platform_approval();

drop trigger if exists delivery_company_courier_platform_approval_assignment
  on public.delivery_courier_assignments;
create trigger delivery_company_courier_platform_approval_assignment
before insert or update of status, courier_user_id, provider_organization_id
on public.delivery_courier_assignments
for each row execute function public.enforce_delivery_company_courier_platform_approval();

create or replace function public.enforce_platform_courier_approval()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_approval text;
begin
  if tg_table_name = 'platform_courier_presence' then
    select p.approval_status into v_approval
    from public.platform_courier_profiles p
    where p.user_id = new.user_id;

    if new.is_available and v_approval is distinct from 'approved' then
      raise exception 'يجب اعتماد مندوب معارف من إدارة المنصة قبل تفعيل التوفر'
        using errcode='42501';
    end if;
    return new;
  end if;

  select p.approval_status into v_approval
  from public.platform_courier_profiles p
  where p.user_id = new.courier_user_id;

  if v_approval is distinct from 'approved'
     and new.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer','delivered') then
    if tg_op = 'INSERT'
       or old.courier_user_id is distinct from new.courier_user_id
       or old.status not in ('accepted','heading_to_pickup','picked_up','heading_to_customer')
       or new.status not in ('accepted','heading_to_pickup','picked_up','heading_to_customer','delivered','failed') then
      raise exception 'مندوب معارف غير معتمد لا يمكنه بدء أو قبول مهام جديدة'
        using errcode='42501';
    end if;
  end if;
  return new;
end;
$function$;

drop trigger if exists platform_courier_approval_presence
  on public.platform_courier_presence;
create trigger platform_courier_approval_presence
before insert or update of is_available, user_id
on public.platform_courier_presence
for each row execute function public.enforce_platform_courier_approval();

drop trigger if exists platform_courier_approval_assignment
  on public.platform_delivery_assignments;
create trigger platform_courier_approval_assignment
before insert or update of status, courier_user_id
on public.platform_delivery_assignments
for each row execute function public.enforce_platform_courier_approval();

revoke all on function public.enforce_delivery_company_courier_platform_approval() from public,anon,authenticated;
revoke all on function public.enforce_platform_courier_approval() from public,anon,authenticated;

-- Rejecting a required document revokes new-task eligibility immediately.
-- Existing in-progress tasks may still complete under the trigger rules above.
create or replace function public.admin_review_courier_application_document(
  p_document_id uuid,
  p_decision text,
  p_note text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_doc public.courier_application_documents%rowtype;
  v_new_account_status text;
begin
  if not public.admin_check_platform_permission('couriers.manage') then
    raise exception 'Platform admin access required' using errcode='42501';
  end if;
  if p_decision not in ('approved','rejected') then
    raise exception 'Invalid document review decision' using errcode='22023';
  end if;

  select * into v_doc
  from public.courier_application_documents
  where id=p_document_id
  for update;
  if not found then
    raise exception 'Courier application document not found' using errcode='P0002';
  end if;

  update public.courier_application_documents
  set review_status=p_decision,
      reviewed_by=(select auth.uid()),
      reviewed_at=now(),
      review_note=coalesce(p_note,'')
  where id=p_document_id;

  insert into public.courier_application_document_review_events(
    document_id,courier_user_id,organization_id,actor_user_id,decision,note
  ) values (
    v_doc.id,v_doc.courier_user_id,v_doc.organization_id,(select auth.uid()),
    p_decision,coalesce(p_note,'')
  );

  if p_decision='rejected'
     and v_doc.document_type in ('identity_front','driving_license','vehicle_registration') then
    if v_doc.organization_id is null then
      update public.platform_courier_profiles
      set approval_status=case when approval_status='approved' then 'suspended' else 'rejected' end,
          reviewed_by=(select auth.uid()),reviewed_at=now(),
          review_note=coalesce(p_note,'تم رفض أحد مستندات الاعتماد'),updated_at=now()
      where user_id=v_doc.courier_user_id;
      update public.platform_courier_presence
      set is_available=false,updated_at=now()
      where user_id=v_doc.courier_user_id;
      select approval_status into v_new_account_status
      from public.platform_courier_profiles where user_id=v_doc.courier_user_id;
    else
      update public.memberships
      set courier_platform_approval_status=case
            when courier_platform_approval_status='approved' then 'suspended' else 'rejected' end,
          courier_platform_reviewed_by=(select auth.uid()),
          courier_platform_reviewed_at=now(),
          courier_platform_review_note=coalesce(p_note,'تم رفض أحد مستندات الاعتماد')
      where organization_id=v_doc.organization_id
        and user_id=v_doc.courier_user_id
        and member_role='staff';
      update public.delivery_courier_presence
      set is_available=false,updated_at=now()
      where organization_id=v_doc.organization_id and user_id=v_doc.courier_user_id;
      select courier_platform_approval_status into v_new_account_status
      from public.memberships
      where organization_id=v_doc.organization_id
        and user_id=v_doc.courier_user_id and member_role='staff';
    end if;
  end if;

  return jsonb_build_object('document_id',p_document_id,'status',p_decision,
    'courier_status',v_new_account_status);
end;
$function$;

revoke all on function public.admin_review_courier_application_document(uuid,text,text) from public,anon;
grant execute on function public.admin_review_courier_application_document(uuid,text,text) to authenticated;

commit;
