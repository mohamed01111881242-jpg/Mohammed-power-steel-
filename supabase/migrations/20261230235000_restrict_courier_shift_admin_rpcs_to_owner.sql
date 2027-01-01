-- Legacy courier permissions must not grant platform-wide courier administration.
-- The current delegated staff model supports support.read/support.manage only;
-- courier shift review/listing therefore remain owner-only.
create or replace function private.admin_review_courier_shift_request(
  p_request_id uuid,
  p_decision text,
  p_note text default ''::text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid;
  v_counterpart uuid;
begin
  if (select auth.uid()) is null or not private.is_platform_admin() then
    raise exception 'Platform owner access required' using errcode='42501';
  end if;
  if p_decision not in ('approved','rejected') then
    raise exception 'Invalid shift decision';
  end if;
  select requester_user_id,counterpart_user_id
    into v_user,v_counterpart
  from public.courier_shift_requests
  where id=p_request_id and status='pending_admin'
  for update;
  if v_user is null then
    raise exception 'Shift request not found or not awaiting review';
  end if;
  update public.courier_shift_requests
  set status=p_decision,
      reviewed_by=auth.uid(),
      reviewed_at=now(),
      review_note=left(trim(coalesce(p_note,'')),1000),
      updated_at=now()
  where id=p_request_id;
  perform private.queue_maaref_notification(
    v_user,
    'courier_shift_decision:'||p_request_id::text,
    'courier_shift',
    case when p_decision='approved' then 'تمت الموافقة على طلب الوردية' else 'تم رفض طلب الوردية' end,
    coalesce(nullif(trim(p_note),''),'تم تحديث حالة طلب الوردية.'),
    'courier.html',
    jsonb_build_object('shift_request_id',p_request_id,'status',p_decision)
  );
  if v_counterpart is not null then
    perform private.queue_maaref_notification(
      v_counterpart,
      'courier_shift_decision_other:'||p_request_id::text,
      'courier_shift',
      'تحديث طلب تبديل الوردية',
      'تم تحديث حالة طلب تبديل الوردية.',
      'courier.html',
      jsonb_build_object('shift_request_id',p_request_id,'status',p_decision)
    );
  end if;
  return true;
end;
$function$;

create or replace function private.admin_list_courier_shift_requests(p_status text default null::text)
returns table(
  request_id uuid,
  requester_email text,
  counterpart_email text,
  courier_source text,
  organization_name text,
  request_type text,
  starts_at timestamptz,
  ends_at timestamptz,
  note text,
  status text,
  review_note text,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if (select auth.uid()) is null or not private.is_platform_admin() then
    raise exception 'Platform owner access required' using errcode='42501';
  end if;
  return query
  select s.id,u.email::text,cu.email::text,s.courier_source,o.name,
         s.request_type,s.starts_at,s.ends_at,s.note,s.status,s.review_note,s.created_at
  from public.courier_shift_requests s
  join auth.users u on u.id=s.requester_user_id
  left join auth.users cu on cu.id=s.counterpart_user_id
  left join public.organizations o on o.id=s.organization_id
  where p_status is null or s.status=p_status
  order by s.created_at desc
  limit 200;
end;
$function$;

revoke all on function private.admin_review_courier_shift_request(uuid,text,text) from public,anon;
grant execute on function private.admin_review_courier_shift_request(uuid,text,text) to authenticated;
revoke all on function private.admin_list_courier_shift_requests(text) from public,anon;
grant execute on function private.admin_list_courier_shift_requests(text) to authenticated;
